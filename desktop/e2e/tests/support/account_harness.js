import { readFile } from 'node:fs/promises';
import { expect } from '@playwright/test';
import { DesktopBrowserHarness } from './desktop_browser_harness.js';
import { installNativeBridge } from './native_bridge.js';

// The relay origin that serves the browser console and its account API. It is
// the production origin because the iPhone shell's scripts only run there;
// every request to it is answered by the routes below.
export const authOrigin = 'https://earthshine.lunaflow.cn';
const bundle = new URL('../../../dist/browser/', import.meta.url);

// Serves the console bundle from the relay origin with a signed-in (`cached`)
// or signed-out account, and the device-a host through `device`. With
// `desktop`, the page also gets the native bridge and its `auth.*` commands.
export class AccountHarness {
  constructor(page, { desktop = false, cached = true } = {}) {
    this.page = page;
    this.desktop = desktop;
    this.cached = cached;
    this.accountSignedIn = cached;
    this.device = new DesktopBrowserHarness(page);
    this.requests = [];
    this.hostRequests = [];
    this.notifications = [];
    this.userId = '123';
    this.logoutStatus = 204;
    this.authorization = null;
    this.authorizationError = null;
    this.pauseAuthorizationCancel = null;
  }

  async install() {
    await this.device.install();
    await this.page.addInitScript(({ cached }) => {
      window.accountUnhandledRejections = [];
      window.addEventListener('unhandledrejection', event => window.accountUnhandledRejections.push(String(event.reason)));
      if (cached && !sessionStorage.getItem('fixture-account-seeded')) {
        sessionStorage.setItem('fixture-account-seeded', 'true');
        localStorage.setItem('seekmoon.account.v1', JSON.stringify({ token: 'ts_fixture-123', user: { user_id: '123', login: 'octocat', avatar_url: '' } }));
      }
    }, { cached: this.cached });
    await this.page.route(`${authOrigin}/console/**`, async route => {
      const path = new URL(route.request().url()).pathname.replace(/^\/console\/(?:releases\/v[^/]+\/)?/, '') || 'index.html';
      const contentType = path.endsWith('.js') ? 'text/javascript' : path.endsWith('.css') ? 'text/css' : path.endsWith('.html') ? 'text/html' : 'application/octet-stream';
      await route.fulfill({ contentType, body: await readFile(new URL(path, bundle)) });
    });
    await this.page.route(`${authOrigin}/assets/**`, async route => {
      const path = new URL(route.request().url()).pathname.slice(1);
      const contentType = path.endsWith('.js') || path.endsWith('.mjs') ? 'text/javascript' : path.endsWith('.css') ? 'text/css' : path.endsWith('.html') ? 'text/html' : 'application/octet-stream';
      await route.fulfill({ contentType, body: await readFile(new URL(path, bundle)) });
    });
    await this.page.route(url => url.origin === authOrigin && (url.pathname === '/' || url.pathname.startsWith('/device/')), async route => {
      if (!route.request().isNavigationRequest()) return route.continue();
      const html = await readFile(new URL('index.html', bundle), 'utf8');
      await route.fulfill({ contentType: 'text/html', body: html });
    });
    // Intercept legacy requests too, so accidental downgrades fail locally.
    await this.page.route(`${authOrigin}/{v1,v2}/auth/**`, async route => {
      const request = route.request();
      const path = new URL(request.url()).pathname;
      this.requests.push({ side: 'api', path, method: request.method(), body: request.postData(), headers: await request.allHeaders() });
      if (path === '/v2/auth/me') {
        const signed = this.accountSignedIn || (request.headers().cookie || '').includes('fixture-account');
        return route.fulfill({ status: signed ? 200 : 401, contentType: 'application/json', body: JSON.stringify({ user_id: this.userId, login: 'octocat', avatar_url: '' }) });
      }
      if (path === '/v2/auth/session') {
        this.accountSignedIn = true;
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(this.account()) });
      }
      if (path === '/v2/auth/logout') {
        this.accountSignedIn = false;
        return route.fulfill({ status: this.logoutStatus, contentType: 'application/json', body: '{"error":"Fixture logout failed"}' });
      }
      if (path === '/v2/auth/login') {
        if (new URL(request.url()).searchParams.get('prompt') !== 'select_account') throw new Error('Explicit login must allow account selection');
        this.accountSignedIn = true;
        const destination = new URL(request.url()).searchParams.get('return_to') || '/console/';
        // Start a fresh navigation: HTTP redirects can bypass page-scoped mocks.
        return route.fulfill({ contentType: 'text/html', body: `<script>location.replace(${JSON.stringify(destination)})</script>` });
      }
      throw new Error(`Unexpected account request: ${path}`);
    });
    if (this.desktop) {
      await this.installDesktopBridge();
    }
  }

  account() { return { token: `ts_fixture-${this.userId}`, user: { user_id: this.userId, login: 'octocat', avatar_url: '' } }; }

  async installDesktopBridge() {
    await installNativeBridge(this.page, {
      hostProtocol: this.device.hostProtocol,
      onNotification: (method, params) => {
        this.notifications.push({ method, params });
      },
      onRequest: async request => {
        this.hostRequests.push(request);
        if (request.method === 'auth.status') return { connected: false, server_url: authOrigin };
        if (request.method === 'account.session') return this.accountSignedIn ? { session: this.account() } : {};
        if (request.method === 'auth.connect') {
          const authorization = this.authorization;
          if (authorization) await authorization.promise;
          if (this.authorizationError) throw new Error(this.authorizationError);
          this.accountSignedIn = true;
          return { connected: false, server_url: authOrigin, user: { login: 'octocat', avatar_url: '' } };
        }
        if (request.method === 'auth.cancel') {
          const authorization = this.authorization;
          if (this.pauseAuthorizationCancel) await this.pauseAuthorizationCancel;
          authorization?.reject(new Error('the sign-in was cancelled'));
          return { connected: false, server_url: authOrigin };
        }
        if (request.method === 'auth.disconnect') { this.accountSignedIn = false; return { connected: false, server_url: authOrigin }; }
        if (request.method === 'remote.access_set') return { connected: false, server_url: authOrigin };
        return this.device.dispatchRpc(request);
      },
    });
  }

  // Opens the console on device-a and dismisses the API-key prompt that a
  // signed-in or desktop page shows for a host without a provider key.
  async goto() {
    await this.page.goto(`${authOrigin}/console/index.html?device=device-a`);
    const dismiss = this.page.getByRole('button', { name: 'Not now', exact: true });
    const hasCookie = (await this.page.context().cookies(authOrigin)).some(cookie => cookie.name === 'session');
    if (!this.device.hostSettings.providers.deepseek.has_api_key && (this.desktop || this.accountSignedIn || hasCookie)) {
      await expect(dismiss).toBeVisible();
      await dismiss.click();
    } else {
      await expect(dismiss).toHaveCount(0);
    }
    await this.page.getByRole('main').waitFor();
  }
}
