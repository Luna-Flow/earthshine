import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// Substitute only the native transport. The production dialog,
// typed codecs and update loop run unchanged in Chromium.
class ExportHarness extends DesktopBrowserHarness {
  constructor(page) {
    super(page);
    this.downloadReply = { opened: false };
  }

  async openDesktop({ browser = false } = {}) {
    await this.install();
    if (!browser) {
      this.mockRpc({ 'session.export': () => this.downloadReply });
      await this.installNative();
    } else {
      await this.page.addInitScript(() => localStorage.setItem('seekmoon.account.v1', JSON.stringify({ token: 'ts_browser-account', user: { user_id: 'browser-account', login: 'browser-user', avatar_url: '' } })));
    }
    await this.page.goto('/index.html?device=device-a');
    await this.openSession();
  }

  replyFor(request) {
    if (request.method === 'session.snapshot') {
      return { html: '<html>Frozen snapshot</html>', json: '{"snapshot":"frozen"}' };
    }
    return super.replyFor(request);
  }

  count(method) { return this.requests.filter(request => request.method === method).length; }

  async openExport() {
    await this.page.locator('main .topbar').getByRole('button', { name: 'Export', exact: true }).click();
    const dialog = this.page.locator('#conversation-export-dialog');
    await expect(dialog).toBeVisible();
    return dialog;
  }
}

test('desktop export downloads through the host and keeps the dialog open after a cancelled save', async ({ page }) => {
  const app = new ExportHarness(page);
  await app.openDesktop();
  const dialog = await app.openExport();
  expect(app.count('session.export')).toBe(0);
  await dialog.getByRole('button', { name: 'Download', exact: true }).click();
  await expect.poll(() => app.count('session.export')).toBe(1);
  await expect(dialog.getByRole('button', { name: 'Download', exact: true })).toBeEnabled();
  await expect(dialog).toBeVisible(); // cancelling the native save is not an error
  expect(app.requests.find(request => request.method === 'session.export').params).toMatchObject({
    session: 'session-1', workspace: '/workspace', archived: false,
  });
  await dialog.getByRole('button', { name: 'Download', exact: true }).click();
  await expect.poll(() => app.count('session.export')).toBe(2);
  await expect(dialog.getByRole('button', { name: 'Download', exact: true })).toBeEnabled();
});

test('browser Work export downloads in the browser without the host export command', async ({ page }) => {
  const app = new ExportHarness(page);
  await app.openDesktop({ browser: true });
  const dialog = await app.openExport();
  const download = page.waitForEvent('download');
  await dialog.getByRole('button', { name: 'Download', exact: true }).click();
  expect((await download).suggestedFilename()).toBe('conversation.html');
  expect(app.count('session.export')).toBe(0);
});

test('Back keeps a dialog above a panel that only covers the page after a resize', async ({ page }) => {
  const app = new ExportHarness(page);
  app.gitBranch = { branch: 'feature/export-dialog' };
  await app.openDesktop();
  // A wide window shows the overview as a rail beside the conversation; a
  // phone-narrow one turns it into a panel over the transcript.
  await page.getByRole('button', { name: 'Show overview', exact: true }).click();
  const overview = page.locator('.conv-overview');
  await expect(overview).toBeVisible();
  const dialog = await app.openExport();
  await page.setViewportSize({ width: 393, height: 851 });
  // The Android shell's Back: true exactly when something closed.
  const back = () => page.evaluate(() => !document.dispatchEvent(new Event('openseek-back', { cancelable: true })));
  expect(await back()).toBe(true);
  await expect(dialog).toBeHidden();
  await expect(overview).toBeVisible();
  expect(await back()).toBe(true);
  await expect(overview).toHaveCount(0);
});
