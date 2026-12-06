import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import {
  bearer,
  connectHost,
  freshUser,
  mustUpgrade,
  Origin,
  registerDevice,
  relay,
  signIn,
  ticket,
  upgrade,
} from "./helpers";

describe("device ownership", () => {
  it("registers a device with an odt_ token stored only as a hash", async () => {
    const alice = await signIn(freshUser("alice"));
    const response = await relay("/v2/devices", {
      method: "POST",
      headers: { ...bearer(alice.token), "Content-Type": "application/json" },
      body: JSON.stringify({ name: "Studio", hostname: "studio.local" }),
    });
    expect(response.status).toBe(201);
    const body = (await response.json()) as { device_token: string; device: { id: string; name: string } };
    expect(body.device_token.startsWith("odt_")).toBe(true);
    // Lowercase, because clients carry the id in a URI authority, which
    // URI parsing lowercases.
    expect(body.device).toEqual({ id: expect.stringMatching(/^d_[0-9a-f]{24}$/), name: "Studio" });
    const row = await env.DB.prepare("SELECT token_hash FROM devices WHERE id = ?")
      .bind(body.device.id)
      .first<{ token_hash: string }>();
    expect(row!.token_hash).not.toBe(body.device_token);
  });

  it("requires an account Bearer; the cookie alone does not register or list devices", async () => {
    expect((await relay("/v2/devices")).status).toBe(401);
    expect((await relay("/v2/devices", { headers: bearer("ts_unknown") })).status).toBe(401);
    expect(
      (
        await relay("/v2/devices", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ name: "x" }),
        })
      ).status,
    ).toBe(401);
  });

  it("shows, tickets and removes only the account's own devices", async () => {
    const alice = await signIn(freshUser("alice"));
    const bob = await signIn(freshUser("bob"));
    const device = await registerDevice(alice.token, "Alice's Mac");

    const aliceList = (await (await relay("/v2/devices", { headers: bearer(alice.token) })).json()) as {
      devices: { id: string; name: string; online: boolean }[];
    };
    expect(aliceList.devices.map((d) => d.id)).toEqual([device.id]);
    expect(aliceList.devices[0]).toMatchObject({ name: "Alice's Mac", hostname: "Alice's Mac", online: false });

    const bobList = (await (await relay("/v2/devices", { headers: bearer(bob.token) })).json()) as {
      devices: unknown[];
    };
    expect(bobList.devices).toEqual([]);

    expect((await ticket(bob.token, device.id)).status).toBe(404);
    expect((await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(bob.token) })).status).toBe(
      404,
    );
    // Another device's token cannot remove it either.
    const bobDevice = await registerDevice(bob.token);
    expect(
      (await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(bobDevice.deviceToken) })).status,
    ).toBe(404);

    expect((await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(alice.token) })).status).toBe(
      204,
    );
    expect((await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(alice.token) })).status).toBe(
      404,
    );
  });

  it("lets a device remove itself with its own token", async () => {
    const alice = await signIn(freshUser("alice"));
    const device = await registerDevice(alice.token);
    const response = await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(device.deviceToken) });
    expect(response.status).toBe(204);
    // Already gone reads as 404, which the desktop treats as done.
    const again = await relay(`/v2/devices/${device.id}`, { method: "DELETE", headers: bearer(device.deviceToken) });
    expect(again.status).toBe(404);
  });
});

describe("connect tickets", () => {
  it("issues a wst_ ticket for sixty seconds that opens exactly one socket", async () => {
    const alice = await signIn(freshUser("alice"));
    const device = await registerDevice(alice.token);
    const host = await connectHost(device.deviceToken);
    expect(host.registered).toEqual({ type: "registered", device: device.id });

    const issued = await ticket(alice.token, device.id);
    expect(issued.status).toBe(200);
    const { ticket: value, expires_in } = (await issued.json()) as { ticket: string; expires_in: number };
    expect(value.startsWith("wst_")).toBe(true);
    expect(expires_in).toBe(60);

    const path = `/v2/devices/${device.id}/ws?ticket=${encodeURIComponent(value)}`;
    const first = await mustUpgrade(path, { Origin });
    expect(await host.control.nextJson()).toMatchObject({ type: "open" });
    const second = await upgrade(path, { Origin });
    expect(second).toBeInstanceOf(Response);
    expect((second as Response).status).toBe(401);
    first.close();
    host.control.close();
  });

  it("refuses a ticket for another device, an expired ticket, no ticket and a foreign origin", async () => {
    const alice = await signIn(freshUser("alice"));
    const one = await registerDevice(alice.token, "one");
    const two = await registerDevice(alice.token, "two");
    const host = await connectHost(two.deviceToken, "two");

    const forOne = ((await (await ticket(alice.token, one.id)).json()) as { ticket: string }).ticket;
    const crossed = await upgrade(`/v2/devices/${two.id}/ws?ticket=${encodeURIComponent(forOne)}`);
    expect((crossed as Response).status).toBe(401);

    const late = ((await (await ticket(alice.token, two.id)).json()) as { ticket: string }).ticket;
    await env.DB.prepare("UPDATE connect_tickets SET expires_at = 0").run();
    expect(((await upgrade(`/v2/devices/${two.id}/ws?ticket=${encodeURIComponent(late)}`)) as Response).status).toBe(
      401,
    );

    expect(((await upgrade(`/v2/devices/${two.id}/ws`)) as Response).status).toBe(401);
    expect(
      ((await upgrade(`/v2/devices/${two.id}/ws?ticket=${encodeURIComponent(alice.token)}`)) as Response).status,
    ).toBe(401);

    const fresh = ((await (await ticket(alice.token, two.id)).json()) as { ticket: string }).ticket;
    const foreign = await upgrade(`/v2/devices/${two.id}/ws?ticket=${encodeURIComponent(fresh)}`, {
      Origin: "https://evil.test",
    });
    expect((foreign as Response).status).toBe(403);
    host.control.close();
  });

  it("answers 503 while the computer is not connected", async () => {
    const alice = await signIn(freshUser("alice"));
    const device = await registerDevice(alice.token);
    const value = ((await (await ticket(alice.token, device.id)).json()) as { ticket: string }).ticket;
    const offline = await upgrade(`/v2/devices/${device.id}/ws?ticket=${encodeURIComponent(value)}`);
    expect((offline as Response).status).toBe(503);
  });
});
