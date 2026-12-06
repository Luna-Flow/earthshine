import { test, expect } from './support/test.js';
import { accountMenuTrigger, selectAccountMenuItem } from './support/account_menu.js';
import { LocalConsoleHarness, browserAccount } from './support/local_console_harness.js';

async function openLocalWork(page, local) {
  await local.device.openSession();
  await expect(page.locator('#task')).toBeEnabled();
}

const storedAccount = page => page.evaluate(() => JSON.parse(localStorage.getItem('seekmoon.account.v1')));

test('local Console reports an account storage failure in Settings and keeps the local host working', async ({ page, baseURL }) => {
  const local = new LocalConsoleHarness(page, baseURL);
  await local.install();
  await page.addInitScript(() => {
    const original = Storage.prototype.getItem;
    Storage.prototype.getItem = function(key) {
      if (key === 'seekmoon.account.v1') throw new Error('Fixture storage unavailable');
      return original.call(this, key);
    };
  });
  await local.goto();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.getByRole('tab', { name: 'Account', exact: true }).click();
  const account = page.getByRole('region', { name: 'Account', exact: true });
  await expect(account.getByText(/Could not read account storage:/)).toBeVisible();
  await page.keyboard.press('Escape');
  await openLocalWork(page, local);
  expect(local.localSockets).toHaveLength(1);
});

test('local Console signs in independently, keeps its account across reload, and logs out without losing local work', async ({ page, baseURL }) => {
  const local = new LocalConsoleHarness(page, baseURL);
  await local.install();
  await local.goto();
  await expect(accountMenuTrigger(page)).toHaveAccessibleName('Account');
  await selectAccountMenuItem(page, 'Sign in');
  await expect(accountMenuTrigger(page)).toHaveAccessibleName(browserAccount.user.login);
  expect(local.localRequests.some(request => request.path === '/v2/auth/login')).toBe(true);
  expect(await storedAccount(page)).toEqual(browserAccount);
  await page.reload();
  await expect(accountMenuTrigger(page)).toHaveAccessibleName(browserAccount.user.login);
  await expect.poll(() => local.localSockets.length).toBeGreaterThan(0);
  // A desktop account change on the host leaves the browser's own account alone.
  local.device.socket.send(JSON.stringify({ jsonrpc: '2.0', method: 'auth.changed', params: {
    connected: true, user: { login: 'different-desktop-user', avatar_url: '' },
  } }));
  await expect(accountMenuTrigger(page)).toHaveAccessibleName(browserAccount.user.login);
  expect(await storedAccount(page)).toEqual(browserAccount);
  expect(local.localRequests.filter(request => request.path.startsWith('/v1/')).every(request => !request.headers.authorization)).toBe(true);
  expect(local.localSockets.every(url => new URL(url).search === '')).toBe(true);
  expect(local.device.ticketRequests).toEqual([]);

  // Logout clears only the browser account and preserves local work.
  await openLocalWork(page, local);
  await page.locator('#task').fill('Keep this local draft');
  const sockets = local.localSockets.length;
  await selectAccountMenuItem(page, 'Account');
  local.logoutStatus = 503;
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await expect(page.getByText('the relay answered HTTP 503', { exact: true })).toBeVisible();
  expect(await storedAccount(page)).toEqual(browserAccount);
  local.logoutStatus = 204;
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await page.keyboard.press('Escape');
  await expect(accountMenuTrigger(page)).toHaveAccessibleName('Account');
  expect(await storedAccount(page)).toBeNull();
  await expect(page.locator('#task')).toHaveValue('Keep this local draft');
  expect(local.localSockets).toHaveLength(sockets);
  expect(local.localRequests.filter(request => request.path === '/v2/auth/logout').every(request =>
    request.headers.authorization === `Bearer ${browserAccount.token}`)).toBe(true);
});

test('a fresh browser opens the local host directly without an account or cookie', async ({ page, baseURL }) => {
  const local = new LocalConsoleHarness(page, baseURL);
  await local.install();
  await page.context().clearCookies();
  await local.goto('/device/host/chat');
  await openLocalWork(page, local);
  expect(await storedAccount(page)).toBeNull();
  expect(await page.context().cookies()).toEqual([]);
  await page.reload();
  await openLocalWork(page, local);
  expect(local.localSockets.length).toBeGreaterThan(0);
  expect(local.device.ticketRequests).toEqual([]);
});
