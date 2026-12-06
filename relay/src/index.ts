// Earthshine relay: accounts (e-mail and GitHub sign-in), devices, the host tunnel and
// Web Push, on Workers + D1 + one Durable Object per device. Everything not
// routed here is the browser frontend bundle, served from static assets.
// Contract: docs/remote-protocol.md ("Authentication", "auth.*", "Relay tunnel").

import {
  accountExchange,
  accountStart,
  browserLogin,
  browserSession,
  githubStart,
  logout,
  me,
  oauthCallback,
} from "./auth";
import {
  clientSocket,
  connectTicket,
  controlSocket,
  dataSocket,
  deleteDevice,
  listDevices,
  registerDevice,
} from "./devices";
import { bindGitHub, codeSignIn, passwordSignIn, resetPassword, sendCode, signUp } from "./email";
import type { Env } from "./env";
import { error, redirect } from "./http";
import { mailBrand, mailFont } from "./mailassets";
import { deleteSubscription, pushKey, putSubscription, testPush } from "./push";
import { signInPage, signInScript } from "./signin";

export { DeviceHub } from "./hub";

type Handler = (request: Request, env: Env, params: string[]) => Promise<Response> | Response;

const segment = "([A-Za-z0-9_-]{1,64})";

const routes: [string, RegExp, Handler][] = [
  ["GET", /^\/healthz$/, () => new Response("ok", { headers: { "Cache-Control": "no-store" } })],

  ["GET", /^\/v1\/auth\/callback$/, (r, e) => oauthCallback(r, e)],
  ["GET", /^\/v2\/auth\/login$/, (r, e) => browserLogin(r, e)],
  ["GET", /^\/v2\/auth\/github$/, (r, e) => browserLogin(r, e)],
  ["GET", /^\/v2\/auth\/account\/start$/, (r, e) => accountStart(r, e)],
  ["GET", /^\/v2\/auth\/signin$/, (r, e) => signInPage(r, e)],
  ["GET", /^\/v2\/auth\/signin\.js$/, () => signInScript()],
  ["GET", /^\/v2\/auth\/signin\/github$/, (r, e) => githubStart(r, e)],
  ["POST", /^\/v2\/auth\/email\/code$/, (r, e) => sendCode(r, e)],
  ["POST", /^\/v2\/auth\/email\/signup$/, (r, e) => signUp(r, e)],
  ["POST", /^\/v2\/auth\/email\/password$/, (r, e) => passwordSignIn(r, e)],
  ["POST", /^\/v2\/auth\/email\/signin$/, (r, e) => codeSignIn(r, e)],
  ["POST", /^\/v2\/auth\/email\/reset$/, (r, e) => resetPassword(r, e)],
  ["POST", /^\/v2\/auth\/github\/bind$/, (r, e) => bindGitHub(r, e)],
  ["POST", /^\/v2\/auth\/account\/exchange$/, (r, e) => accountExchange(r, e)],
  ["POST", /^\/v2\/auth\/session$/, (r, e) => browserSession(r, e)],
  ["GET", /^\/v2\/auth\/me$/, (r, e) => me(r, e)],
  ["POST", /^\/v2\/auth\/logout$/, (r, e) => logout(r, e)],

  ["GET", /^\/v2\/devices$/, (r, e) => listDevices(r, e)],
  ["POST", /^\/v2\/devices$/, (r, e) => registerDevice(r, e)],
  ["DELETE", new RegExp(`^/v2/devices/${segment}$`), (r, e, [id]) => deleteDevice(r, e, id!)],
  ["POST", new RegExp(`^/v2/devices/${segment}/connect-ticket$`), (r, e, [id]) => connectTicket(r, e, id!)],
  ["GET", new RegExp(`^/v2/devices/${segment}/ws$`), (r, e, [id]) => clientSocket(r, e, id!)],

  ["GET", /^\/v1\/tunnel$/, (r, e) => controlSocket(r, e)],
  ["GET", /^\/v1\/tunnel\/([A-Za-z0-9_.-]{1,160})$/, (r, e, [stream]) => dataSocket(r, e, stream!)],

  ["GET", /^\/v2\/mail\/brand-(light|dark)\.png$/, (_r, _e, [scheme]) => mailBrand(scheme as "light" | "dark")],
  ["GET", /^\/v2\/mail\/fonts\/(sans|serif)\.woff2$/, (_r, e, [kind]) => mailFont(e, kind as "sans" | "serif")],

  ["GET", /^\/v2\/push\/key$/, (_r, e) => pushKey(e)],
  ["PUT", /^\/v2\/push\/subscription$/, (r, e) => putSubscription(r, e)],
  ["DELETE", /^\/v2\/push\/subscription$/, (r, e) => deleteSubscription(r, e)],
  ["POST", /^\/v2\/push\/test$/, (r, e) => testPush(r, e)],
];

/** Links from older builds: `/d/<device>/…` and `/console/…` open the current frontend. */
function legacy(url: URL): Response | null {
  const device = /^\/d\/([^/]+)(?:\/.*)?$/.exec(url.pathname);
  if (device) return redirect(`/device/${device[1]}/chat`);
  if (url.pathname === "/console" || url.pathname.startsWith("/console/")) return redirect(`/${url.search}`);
  return null;
}

export async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  let pathMatched = false;
  for (const [method, pattern, handler] of routes) {
    const match = pattern.exec(url.pathname);
    if (!match) continue;
    pathMatched = true;
    if (method === request.method || (method === "GET" && request.method === "HEAD")) {
      return handler(request, env, match.slice(1));
    }
  }
  if (pathMatched) return error(405, "method not allowed");
  if (url.pathname.startsWith("/v1/") || url.pathname.startsWith("/v2/")) return error(404, "not found");
  return legacy(url) ?? env.ASSETS.fetch(request);
}

export default {
  async fetch(request, env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (e) {
      console.error("unhandled", e);
      return error(500, "the relay failed to answer");
    }
  },
} satisfies ExportedHandler<Env>;
