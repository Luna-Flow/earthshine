// One Durable Object per device. It holds the host's control socket and
// splices each browser socket to the data socket the host dials back for it,
// frame for frame, without reading the client protocol. All sockets use the
// WebSocket Hibernation API, so an idle device costs nothing; protocol-level
// pings are answered by the runtime without waking the object.

import { DurableObject } from "cloudflare:workers";
import { constantTimeEqual, hashToken, newToken } from "./crypto";
import type { Env } from "./env";
import { notifyAccount, type HostEvent } from "./push";

/** How long a browser socket may wait for the host to dial its data socket. */
export const PairTimeoutMs = 30_000;
/** Frames a browser may send before its data socket arrives. */
const MaxPendingFrames = 256;
const MaxPendingBytes = 8 * 1024 * 1024;

type Attachment =
  | { kind: "control"; device: string; user: string; tokenHash: string; name: string; registered: boolean }
  | { kind: "client"; stream: string; opened: number; paired: boolean }
  | { kind: "data"; stream: string };

type Frame = string | ArrayBuffer;

function attachment(ws: WebSocket): Attachment {
  return ws.deserializeAttachment() as Attachment;
}

/** A close code that may be sent on: the reserved 1005/1006/1015 and out-of-range codes become 1000. */
function sendableCode(code: number): number {
  if (code === 1000 || (code >= 1001 && code <= 1014 && code !== 1005 && code !== 1006)) return code;
  return code >= 3000 && code <= 4999 ? code : 1000;
}

function safeClose(ws: WebSocket, code = 1000, reason = ""): void {
  try {
    ws.close(sendableCode(code), reason.slice(0, 120));
  } catch {
    // Already closed or closing.
  }
}

function safeSend(ws: WebSocket, frame: Frame): boolean {
  try {
    ws.send(frame);
    return true;
  } catch {
    return false;
  }
}

function frameBytes(frame: Frame): number {
  return typeof frame === "string" ? frame.length * 3 : frame.byteLength;
}

export class DeviceHub extends DurableObject<Env> {
  /** Browser frames received before their data socket arrived, by stream. Lost if the object hibernates first; the pairing timeout then closes the socket. */
  private pending = new Map<string, { frames: Frame[]; bytes: number }>();

  async fetch(request: Request): Promise<Response> {
    const kind = request.headers.get("x-relay-kind");
    switch (kind) {
      case "control":
        return this.acceptControl(request);
      case "client":
        return this.acceptClient(request.headers.get("x-relay-device")!);
      case "data":
        return this.acceptData(request.headers.get("x-relay-stream")!);
      default:
        return new Response("not found", { status: 404 });
    }
  }

  /** Whether a registered host is connected now. */
  async online(): Promise<boolean> {
    return this.control() !== undefined;
  }

  /** The device was deleted: tell the host (terminal `fail`) and close everything. */
  async revoke(message: string): Promise<void> {
    for (const ws of this.ctx.getWebSockets("control")) {
      safeSend(ws, JSON.stringify({ type: "fail", message }));
      safeClose(ws, 4001, "device revoked");
    }
    this.closeStreams(1001, "device revoked");
  }

  private control(): WebSocket | undefined {
    return this.ctx
      .getWebSockets("control")
      .find((ws) => ws.readyState === WebSocket.OPEN && (attachment(ws) as { registered?: boolean }).registered);
  }

  private accept(tags: string[], value: Attachment): { client: WebSocket; server: WebSocket } {
    const [client, server] = Object.values(new WebSocketPair()) as [WebSocket, WebSocket];
    this.ctx.acceptWebSocket(server, tags);
    server.serializeAttachment(value);
    return { client, server };
  }

  private acceptControl(request: Request): Response {
    const { client } = this.accept(["control"], {
      kind: "control",
      device: request.headers.get("x-relay-device")!,
      user: request.headers.get("x-relay-user")!,
      tokenHash: request.headers.get("x-relay-token-hash")!,
      name: decodeURIComponent(request.headers.get("x-relay-name") ?? ""),
      registered: false,
    });
    return new Response(null, { status: 101, webSocket: client });
  }

  private async acceptClient(device: string): Promise<Response> {
    const control = this.control();
    if (!control) return new Response("this computer is not connected", { status: 503 });
    const stream = `${device}.${newToken("", 16)}`;
    const { client } = this.accept(["client", `c:${stream}`], {
      kind: "client",
      stream,
      opened: Date.now(),
      paired: false,
    });
    safeSend(control, JSON.stringify({ type: "open", stream }));
    const alarm = await this.ctx.storage.getAlarm();
    if (alarm === null) await this.ctx.storage.setAlarm(Date.now() + PairTimeoutMs);
    return new Response(null, { status: 101, webSocket: client });
  }

  private acceptData(stream: string): Response {
    const waiting = this.ctx
      .getWebSockets(`c:${stream}`)
      .find((ws) => ws.readyState === WebSocket.OPEN && !(attachment(ws) as { paired: boolean }).paired);
    if (!waiting) return new Response("no such stream", { status: 404 });
    const { client, server } = this.accept(["data", `d:${stream}`], { kind: "data", stream });
    waiting.serializeAttachment({ ...(attachment(waiting) as object), paired: true });
    const buffered = this.pending.get(stream);
    this.pending.delete(stream);
    for (const frame of buffered?.frames ?? []) safeSend(server, frame);
    return new Response(null, { status: 101, webSocket: client });
  }

  private twin(prefix: "c:" | "d:", stream: string): WebSocket | undefined {
    return this.ctx.getWebSockets(prefix + stream).find((ws) => ws.readyState === WebSocket.OPEN);
  }

  private closeStreams(code: number, reason: string): void {
    for (const ws of [...this.ctx.getWebSockets("client"), ...this.ctx.getWebSockets("data")]) {
      safeClose(ws, code, reason);
    }
    this.pending.clear();
  }

  async webSocketMessage(ws: WebSocket, message: Frame): Promise<void> {
    const self = attachment(ws);
    switch (self.kind) {
      case "control":
        return this.controlMessage(ws, self, message);
      case "client": {
        const data = this.twin("d:", self.stream);
        if (data) {
          safeSend(data, message);
          return;
        }
        const queue = this.pending.get(self.stream) ?? { frames: [], bytes: 0 };
        queue.frames.push(message);
        queue.bytes += frameBytes(message);
        this.pending.set(self.stream, queue);
        if (queue.frames.length > MaxPendingFrames || queue.bytes > MaxPendingBytes) {
          this.pending.delete(self.stream);
          safeClose(ws, 1013, "the computer did not answer in time");
        }
        return;
      }
      case "data": {
        const client = this.twin("c:", self.stream);
        if (client) safeSend(client, message);
        else safeClose(ws, 1000, "client gone");
        return;
      }
    }
  }

  private async controlMessage(
    ws: WebSocket,
    self: Extract<Attachment, { kind: "control" }>,
    message: Frame,
  ): Promise<void> {
    let frame: Record<string, unknown> | null = null;
    if (typeof message === "string") {
      try {
        const parsed: unknown = JSON.parse(message);
        if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) frame = parsed as Record<string, unknown>;
      } catch {
        frame = null;
      }
    }
    if (!self.registered) {
      if (frame?.type !== "register" || typeof frame.device_token !== "string") {
        safeClose(ws, 1002, "expected register");
        return;
      }
      if (!constantTimeEqual(await hashToken(frame.device_token), self.tokenHash)) {
        safeSend(ws, JSON.stringify({ type: "fail", message: "The device token does not match this connection." }));
        safeClose(ws, 1008, "registration refused");
        return;
      }
      // The newest connection wins: a reconnecting host replaces a stale one,
      // and the streams spliced to the old connection go with it.
      for (const other of this.ctx.getWebSockets("control")) {
        if (other !== ws) safeClose(other, 4000, "replaced by a newer connection");
      }
      this.closeStreams(1012, "the computer reconnected");
      const name = typeof frame.name === "string" ? frame.name.trim().slice(0, 200) : "";
      ws.serializeAttachment({ ...self, registered: true, name: name || self.name });
      safeSend(ws, JSON.stringify({ type: "registered", device: self.device }));
      if (name && name !== self.name) {
        this.ctx.waitUntil(
          this.env.DB.prepare("UPDATE devices SET name = ? WHERE id = ?").bind(name, self.device).run().then(() => undefined),
        );
      }
      return;
    }
    if (frame?.type === "notify" && frame.event && typeof frame.event === "object") {
      this.ctx.waitUntil(
        notifyAccount(this.env, {
          user: self.user,
          device: self.device,
          deviceName: self.name,
          event: frame.event as HostEvent,
        }).catch(() => undefined),
      );
    }
    // Anything else from the host is dropped, as the protocol allows.
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    this.closed(ws, code, reason);
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    this.closed(ws, 1011, "connection error");
  }

  private closed(ws: WebSocket, code: number, reason: string): void {
    safeClose(ws, code, reason);
    const self = attachment(ws);
    switch (self.kind) {
      case "control":
        // A dropped control connection closes every stream of the device,
        // unless a newer registered connection already took over.
        if (self.registered && this.control() === undefined) this.closeStreams(1001, "the computer disconnected");
        return;
      case "client": {
        this.pending.delete(self.stream);
        const data = this.twin("d:", self.stream);
        if (data) safeClose(data, code, reason);
        return;
      }
      case "data": {
        const client = this.twin("c:", self.stream);
        if (client) safeClose(client, code, reason);
        return;
      }
    }
  }

  /** Close browser sockets whose host never dialed back; re-arm for the rest. */
  async alarm(): Promise<void> {
    const now = Date.now();
    let next: number | null = null;
    for (const ws of this.ctx.getWebSockets("client")) {
      const self = attachment(ws) as Extract<Attachment, { kind: "client" }>;
      if (self.paired || ws.readyState !== WebSocket.OPEN) continue;
      const deadline = self.opened + PairTimeoutMs;
      if (deadline <= now) {
        this.pending.delete(self.stream);
        safeClose(ws, 1013, "the computer did not answer in time");
      } else {
        next = next === null ? deadline : Math.min(next, deadline);
      }
    }
    if (next !== null) await this.ctx.storage.setAlarm(next);
  }
}
