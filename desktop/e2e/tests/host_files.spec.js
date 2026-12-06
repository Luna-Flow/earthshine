import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const source = page => page.locator('#viewer-host');

test('Host Quick Open retains both file and workspace-symbol shortcuts', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.onRpc('lsp.workspace_symbols', () => ({
    symbols: [{ name: 'fixture_symbol', path: 'src/main.mbt', kind: 12, container: null, range: { start: { line: 1, col: 0 }, end: { line: 1, col: 14 } } }],
  }));
  await app.install(); await app.goto(); await app.openSession();
  await page.keyboard.press('ControlOrMeta+p');
  const files = page.getByRole('dialog', { name: 'Search workspace files', exact: true });
  await expect(files).toBeVisible();
  await page.locator('#quick-open-input').press('Escape');
  await expect(files).toBeHidden();
  await page.keyboard.press('ControlOrMeta+t');
  const palette = page.getByRole('dialog', { name: 'Search workspace symbols', exact: true });
  await expect(palette).toBeVisible();
  await expect(palette.getByRole('option')).toContainText(['fixture_symbol']);
  expect(app.requests.some(request => request.method === 'fs.search_files')).toBe(true);
  expect(app.requests.some(request => request.method === 'lsp.workspace_symbols')).toBe(true);
});

test('preview_open reuses Local file reads and the existing HTML preview command', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const native = [];
  app.onRpc(/^browser\./, request => { native.push(request); return {}; });
  await app.install();
  await app.installNative();
  await page.goto('/index.html');
  await app.openSession();
  const preview = path => page.evaluate(path => window.desktopEvent('openseek.preview.open_requested', { kind: 'local', session: 'session-1', workspace: '/workspace', path }), path);
  await preview('src/main.mbt');
  await expect(source(page)).toContainText(/fn\s+main/);
  expect(app.requests.filter(r => r.method === 'fs.read_file' && r.params.path === '/workspace/src/main.mbt')).toHaveLength(1);
  await preview('docs/report.pdf');
  await expect(page.locator('#openseek-office-surface')).toHaveAttribute('data-pdf-painted', 'true');
  await preview('docs/report.docx');
  await expect(page.locator('.word-page')).toBeVisible();
  await preview('index.htm');
  await expect.poll(() => native.some(r => r.method === 'browser.preview' && r.params.path === '/workspace/index.htm' && r.params.root === '/workspace' && r.params.session === 'session-1')).toBe(true);
});
