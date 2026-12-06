import { evictDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import {
  bearer,
  connectHost,
  freshUser,
  mustUpgrade,
  registerDevice,
  relay,
  signIn,
  ticket,
  upgrade,
  type Socket,
} from "./helpers";

/** A signed-in account, its device and a registered fake host. */
async function online() {
  const account = await signIn(freshUser("host"));
  const device = await registerDevice(account.token);
  const host = await connectHost(device.deviceToken);
  return { account, device, host };
}

/** A browser client and the host's data socket for it, spliced by the relay. */
async function splice(account: { token: string }, device: { id: string }, control: Socket) {
  const value = ((await (await ticket(account.token, device.id)).json()) as { ticket: string }).ticket;
  const client = await mustUpgrade(`/v2/devices/${device.id}/ws?ticket=${encodeURIComponent(value)}`);
  const open = await control.nextJson<{ type: string; stream: string }>();
  expect(open.type).toBe("open");
  expect(open.stream.startsWith(`${device.id}.`)).toBe(true);
  return { client, stream: open.stream };
}

describe("the tunnel", () => {
  it("registers a host and reports it online", async () => {
    const { account, device, host } = await online();
    expect(host.registered).toEqual({ type: "registered", device: device.id });
    const list = (await (await relay("/v2/devices", { headers: bearer(account.token) })).json()) as {
      devices: { online: boolean }[];
    };
    expect(list.devices[0]!.online).toBe(true);
    host.control.close();
    await host.control.waitClosed();
  });

  it("splices client and data sockets frame for frame in both directions", async () => {
    const { account, device, host } = await online();
    const { client, stream } = await splice(account, device, host.control);
    // Sent before the host dialed back: held, then delivered in order.
    client.send('{"jsonrpc":"2.0","id":1,"method":"a"}');
    client.send('{"jsonrpc":"2.0","id":2,"method":"b"}');
    const data = await mustUpgrade(`/v1/tunnel/${stream}`);
    expect(await data.next()).toBe('{"jsonrpc":"2.0","id":1,"method":"a"}');
    expect(await data.next()).toBe('{"jsonrpc":"2.0","id":2,"method":"b"}');
    client.send("after pairing");
    expect(await data.next()).toBe("after pairing");
    data.send('{"jsonrpc":"2.0","method":"agent.connected","params":{"protocol":1}}');
    expect(await client.next()).toBe('{"jsonrpc":"2.0","method":"agent.connected","params":{"protocol":1}}');

    // A stream pairs once.
    expect(((await upgrade(`/v1/tunnel/${stream}`)) as Response).status).toBe(404);
    client.close();
    host.control.close();
  });

  it("keeps splicing after the hub hibernates", async () => {
    const { account, device, host } = await online();
    const { client, stream } = await splice(account, device, host.control);
    const data = await mustUpgrade(`/v1/tunnel/${stream}`);
    await evictDurableObject(env.DEVICE_HUB.get(env.DEVICE_HUB.idFromName(device.id)));
    client.send("woken");
    expect(await data.next()).toBe("woken");
    data.send("reply");
    expect(await client.next()).toBe("reply");
    const list = (await (await relay("/v2/devices", { headers: bearer(account.token) })).json()) as {
      devices: { online: boolean }[];
    };
    expect(list.devices[0]!.online).toBe(true);
    host.control.close();
    await client.waitClosed();
  });

  it("keeps concurrent clients apart", async () => {
    const { account, device, host } = await online();
    const a = await splice(account, device, host.control);
    const b = await splice(account, device, host.control);
    const dataA = await mustUpgrade(`/v1/tunnel/${a.stream}`);
    const dataB = await mustUpgrade(`/v1/tunnel/${b.stream}`);
    a.client.send("to a");
    b.client.send("to b");
    expect(await dataA.next()).toBe("to a");
    expect(await dataB.next()).toBe("to b");
    dataB.send("from b");
    expect(await b.client.next()).toBe("from b");
    host.control.close();
  });

  it("closes the data socket when its client closes", async () => {
    const { account, device, host } = await online();
    const { client, stream } = await splice(account, device, host.control);
    const data = await mustUpgrade(`/v1/tunnel/${stream}`);
    client.close(4321, "bye");
    const closed = await data.waitClosed();
    expect(closed.code).toBe(4321);
    host.control.close();
  });

  it("closes the client when its data socket closes", async () => {
    const { account, device, host } = await online();
    const { client, stream } = await splice(account, device, host.control);
    const data = await mustUpgrade(`/v1/tunnel/${stream}`);
    data.close(1000, "host done");
    expect((await client.waitClosed()).code).toBe(1000);
    // The host stays registered for the next client.
    const again = await splice(account, device, host.control);
    again.client.close();
    host.control.close();
  });

  it("closes every stream when the control connection drops", async () => {
    const { account, device, host } = await online();
    const paired = await splice(account, device, host.control);
    const data = await mustUpgrade(`/v1/tunnel/${paired.stream}`);
    const waiting = await splice(account, device, host.control);
    host.control.close(1001, "going away");
    await Promise.all([paired.client.waitClosed(), data.waitClosed(), waiting.client.waitClosed()]);
    const list = (await (await relay("/v2/devices", { headers: bearer(account.token) })).json()) as {
      devices: { online: boolean }[];
    };
    expect(list.devices[0]!.online).toBe(false);
  });

  it("lets a reconnecting host replace its stale control connection", async () => {
    const { account, device, host } = await online();
    const second = await connectHost(device.deviceToken);
    expect(second.registered).toEqual({ type: "registered", device: device.id });
    await host.control.waitClosed();
    const { client } = await splice(account, device, second.control);
    client.close();
    second.control.close();
  });

  it("refuses a revoked device token with fail", async () => {
    const account = await signIn(freshUser("host"));
    const device = await registerDevice(account.token);
    await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(account.token) });
    const { control, registered } = await connectHost(device.deviceToken);
    expect(registered.type).toBe("fail");
    expect(typeof registered.message).toBe("string");
    await control.waitClosed();
  });

  it("refuses a control socket without the device token header with fail", async () => {
    const control = await mustUpgrade("/v1/tunnel");
    expect((await control.nextJson()).type).toBe("fail");
    await control.waitClosed();
  });

  it("refuses a register frame whose token differs from the header", async () => {
    const account = await signIn(freshUser("host"));
    const device = await registerDevice(account.token);
    const control = await mustUpgrade("/v1/tunnel", bearer(device.deviceToken));
    control.send(JSON.stringify({ type: "register", device_token: "odt_other", name: "x" }));
    expect((await control.nextJson()).type).toBe("fail");
    await control.waitClosed();
  });

  it("sends fail to a connected host when its device is removed, and closes its streams", async () => {
    const { account, device, host } = await online();
    const { client, stream } = await splice(account, device, host.control);
    const data = await mustUpgrade(`/v1/tunnel/${stream}`);
    const removed = await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(account.token) });
    expect(removed.status).toBe(204);
    expect((await host.control.nextJson()).type).toBe("fail");
    await Promise.all([host.control.waitClosed(), client.waitClosed(), data.waitClosed()]);
  });

  it("does not pair a data socket for an unknown stream", async () => {
    const { device, host } = await online();
    expect(((await upgrade(`/v1/tunnel/${device.id}.nope`)) as Response).status).toBe(404);
    expect(((await upgrade(`/v1/tunnel/nodot`)) as Response).status).toBe(404);
    host.control.close();
  });
});
