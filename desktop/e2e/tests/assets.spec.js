import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('packaged assets stay under /assets/ across navigation and reload: host base', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture assets' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: '```mermaid\nflowchart LR\nAsset --> Loaded\n```' } } },
  ];
  await app.install();
  // Proton prepends its own root base before running application scripts;
  // root-absolute resource paths do not depend on it.
  await page.route('**/index.html*', async route => {
    const response = await route.fetch();
    const origin = new URL(route.request().url()).origin;
    await route.fulfill({ response, body: (await response.text()).replace(
      '<head>', `<head><base href="${origin}/">`,
    ) });
  });
  const assets = [];
  page.on('response', response => {
    if (['script', 'stylesheet', 'font'].includes(response.request().resourceType())) {
      assets.push({ url: response.url(), status: response.status() });
    }
  });
  await page.goto('/index.html?device=device-a');
  await expect(page.locator('base')).toHaveCount(1);
  await app.openSession();
  await expect(page.locator('.chat-mermaid svg')).toContainText('Loaded');
  await page.reload();
  await expect(page.locator('.chat-mermaid svg')).toContainText('Loaded');
  expect(assets.some(asset => asset.url.endsWith('/assets/frontend.js'))).toBe(true);
  expect(assets.some(asset => asset.url.endsWith('/assets/mermaid/mermaid.esm.min.mjs'))).toBe(true);
  for (const asset of assets) {
    expect(new URL(asset.url).pathname).toMatch(/^\/assets\//);
    expect(asset.status).toBe(200);
  }
});

test('the bundled UI and reading faces load instead of a system fallback', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture in the reading face' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: 'Roman and *italic* reading text.' } } },
  ];
  await app.install();
  const fonts = [];
  page.on('response', response => {
    if (response.request().resourceType() === 'font') {
      fonts.push({ path: new URL(response.url()).pathname, status: response.status() });
    }
  });
  await page.goto('/index.html?device=device-a');
  await app.openSession();
  await expect(page.locator('.msg-content em')).toHaveText('italic');
  await page.evaluate(() => document.fonts.ready);
  const loaded = await page.evaluate(() => [...document.fonts]
    .filter(face => face.status === 'loaded')
    .map(face => `${face.family.replace(/["']/g, '')} ${face.style}`));
  expect(loaded).toContain('IBM Plex Sans Variable normal');
  expect(loaded).toContain('Source Serif 4 Variable normal');
  expect(loaded).toContain('Source Serif 4 Variable italic');
  for (const font of fonts.filter(font => /ibm-plex-sans|source-serif-4/.test(font.path))) {
    expect(font.path).toMatch(/^\/assets\/fonts\/ui\//);
    expect(font.status).toBe(200);
  }
});
