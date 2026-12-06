import { expect } from '@playwright/test';

// The right panel, open by default on a conversation's Overview tab.
export const panelToggle = page => page.getByRole('button', { name: /^(Show|Hide) panel$/ });

// Show the right panel if the person closed it.
export async function showPanel(page) {
  const toggle = panelToggle(page);
  await expect(toggle).toHaveCount(1);
  if (await toggle.getAttribute('aria-label') === 'Show panel') await toggle.click();
  await expect(page.getByRole('button', { name: 'Hide panel', exact: true })).toBeVisible();
}

// Hide the right panel, for a test that needs the conversation's full width.
// A narrow (phone) layout starts with it closed, so there is nothing to do.
// (A phone shell may hide the toggle once the panel is closed.)
export async function hidePanel(page) {
  const hide = page.getByRole('button', { name: 'Hide panel', exact: true });
  if (await hide.count() === 0) return;
  await hide.click();
  await expect(hide).toHaveCount(0);
}

// The `+` menu that opens another tab beside the strip's tabs.
export async function openNewTabMenu(page) {
  await page.locator('#dock-new-tab').click();
  const menu = page.getByRole('menu', { name: 'New tab', exact: true });
  await expect(menu).toBeVisible();
  return menu;
}

// Open a dock tab by its launcher name (Files, Search, Review, Jobs, ...),
// from the `+` menu while the strip has tabs, or from the empty strip's
// launcher.
export async function openDockTab(page, name) {
  await showPanel(page);
  const launcher = page.locator('.dock-launcher');
  if (await launcher.isVisible()) {
    await launcher.getByRole('button', { name: new RegExp(`^${name} `) }).click();
    return;
  }
  const menu = await openNewTabMenu(page);
  await menu.getByRole('menuitem', { name, exact: true }).click();
}

// Close the conversation's Overview tab. As the strip's only tab, closing it
// also closes the panel: the empty dock a test may want to start from.
export async function closeOverviewTab(page) {
  const tab = page.locator('.editor-tab', { hasText: /^Overview$/ });
  await tab.getByRole('button', { name: 'Close', exact: true }).click();
  await expect(tab).toHaveCount(0);
}
