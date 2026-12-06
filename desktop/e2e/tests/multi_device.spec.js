import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// A relay page holds every online device of its account, so the Work list
// opens a device conversation in place and the page's history owns that
// device's routes.
test('a device-less page opens a device conversation in place and Back returns to it', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions = [{ id: 'session-1', title: 'Device work', updated_at_ms: 1 }];
  await app.install();
  await page.goto('/');
  await expect.poll(() => app.socket !== null).toBe(true);
  await page.evaluate(() => { window.sameDocument = true; });
  await page.locator('aside .conversation-open').filter({ hasText: 'Device work' }).click();
  await expect(page).toHaveURL(/\/device\/device-a\/chat\/session\/session-1$/);
  expect(await page.evaluate(() => window.sameDocument)).toBe(true);
  // The device-less path is not a device route, so returning to it loads
  // the home again.
  await page.goBack();
  await expect.poll(() => new URL(page.url()).pathname).toBe('/');
});
