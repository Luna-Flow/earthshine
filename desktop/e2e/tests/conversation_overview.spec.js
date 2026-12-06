import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { openDockTab, openNewTabMenu } from './support/dock.js';

test('a conversation opens on its overview tab, which the titlebar toggle hides and brings back', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.gitBranch = { branch: 'feature/overview-layout' };
  await app.install();
  await app.goto();
  await app.openSession();

  // The right panel starts open on the conversation's overview, beside its
  // messages.
  const panel = page.getByRole('complementary', { name: 'Overview' });
  await expect(panel).toBeVisible();
  await expect(panel.getByRole('button', { name: 'Changes', exact: true })).toBeVisible();
  await expect(page.locator('.transcript .msg-content', { hasText: 'Show the browser fixture' })).toBeVisible();
  await expect(page.locator('.editor-tab.active')).toHaveText('Overview');

  // The toggle closes the panel, and opens it again on the overview.
  await page.getByRole('button', { name: 'Hide overview', exact: true }).click();
  await expect(panel).toBeHidden();
  await expect(page.getByRole('button', { name: 'Show panel', exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Show overview', exact: true }).click();
  await expect(panel).toBeVisible();

  // Another tab covers it; the toggle returns to the overview without
  // closing that tab.
  await openDockTab(page, 'Files');
  await expect(panel).toBeHidden();
  await page.getByRole('button', { name: 'Show overview', exact: true }).click();
  await expect(panel).toBeVisible();
  await expect(page.locator('.editor-tab')).toHaveText(['Overview', 'Open File']);

  // Closed, the tab is offered again by the `+` menu.
  await page.locator('.editor-tab', { hasText: 'Overview' }).getByRole('button', { name: 'Close', exact: true }).click();
  await expect(panel).toBeHidden();
  const menu = await openNewTabMenu(page);
  await menu.getByRole('menuitem', { name: 'Overview', exact: true }).click();
  await expect(panel).toBeVisible();
});
