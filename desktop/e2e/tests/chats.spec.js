import { test, expect } from './support/test.js';
import { AccountHarness } from './support/account_harness.js';

test('a project draft survives account sign-out', async ({ page }) => {
  const app = new AccountHarness(page, { desktop: true });
  await app.install();
  await app.goto();
  await app.device.openSession();
  await page.locator('#task').fill('Keep this project draft');
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.getByRole('tab', { name: 'Account', exact: true }).click();
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await page.getByRole('dialog', { name: 'Settings', exact: true })
    .getByRole('button', { name: 'Dismiss', exact: true }).click();
  await app.device.openSession();
  await expect(page.locator('#task')).toHaveValue('Keep this project draft');
  await page.locator('#send').click();
  await expect.poll(() => app.hostRequests.find(request => request.method === 'agent.start')?.params.task).toBe('Keep this project draft');
});
