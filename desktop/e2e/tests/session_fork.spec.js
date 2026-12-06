import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const event = (sequence, kind, payload) => ({ sequence, item: { kind, payload } });
const history = [
  event(1, 'user', { content: 'Explore the first approach.' }),
  event(2, 'assistant', { content: 'First answer.' }),
  event(3, 'terminal', { kind: 'finished', message: 'First answer.' }),
  event(4, 'user', { content: 'Explore another approach.' }),
  event(5, 'assistant', { content: 'Let me investigate.' }),
  event(6, 'terminal', { kind: 'finished', message: 'Second answer.' }),
  event(7, 'user', { content: 'Continue working.' }),
  event(8, 'assistant', { content: 'Still working.' }),
];

async function setup(page, minimal, child = false, events = history) {
  await page.addInitScript(value => localStorage.setItem('openseek.minimal_transcript', String(value)), minimal);
  const app = new DesktopBrowserHarness(page);
  app.liveSessions.push({ id: 'session-other', title: 'Other conversation', updated_at_ms: 2 });
  if (child) app.liveSessions.push({ id: 'session-1-sr-1', title: 'Subtask answer', updated_at_ms: 3 });
  app.sessionEvents = events;
  const sourceSessions = new Set(app.liveSessions.map(session => session.id));
  const replies = new Map();
  const fork = request => {
    const session = 'fork-session';
    const title = request.params.source_title;
    replies.set(session, events.filter(e => e.sequence <= request.params.through));
    app.liveSessions.push({ id: session, title, updated_at_ms: 10 });
    return { session, title };
  };
  app.mockRpc({
    'session.fork': fork,
    'session.load': request => {
      // A newly created chat has no source history, including when the
      // post-send reload races the first render.
      const events = replies.get(request.params.session)
        ?? (sourceSessions.has(request.params.session) ? app.sessionEvents : []);
      return { session: { version: 1, id: request.params.session, events }, watermark: events.at(-1)?.sequence ?? 0, prediction: null };
    },
  });
  await app.install();
  await app.goto();
  await page.getByText('Rabbita browser fixture', { exact: true }).first().click();
  await expect(page.locator('#transcript')).toContainText('First answer.');
  return app;
}

const retractions = app => app.requests
  .filter(r => r.method === 'agent.command' && r.params.command?.command === 'retract');
const starts = app => app.requests.filter(r => r.method === 'agent.start');

test('minimal Fork uses the terminal boundary and opens an idle copy', async ({ page }) => {
  const app = await setup(page, true);
  const buttons = page.getByRole('button', { name: 'Fork from here', exact: true });
  expect(await buttons.first().textContent()).toBe('');
  app.rpcDelays.set('session.fork', 500);
  await buttons.first().focus();
  await page.keyboard.press('Enter');
  await expect(buttons.first()).toBeDisabled();
  await expect(buttons.last()).toBeDisabled();
  await expect(page.locator('.message-fork-spinner')).toHaveCount(1);
  await expect(page.locator('.conversation-row[title="fork-session"]')).toHaveClass(/active/);
  await expect(page.getByRole('button', { name: 'Fork from here', exact: true })).toHaveCount(1);
  await expect(page.locator('#transcript')).not.toContainText('Second answer.');
  await expect(page.locator('#transcript')).not.toContainText('Still working.');
  await expect(page.getByRole('textbox', { name: 'Ask Earthshine to inspect, edit, or explain this workspace.', exact: true })).toBeFocused();
  expect(app.requests.filter(r => r.method === 'session.fork').map(r => r.params.through)).toEqual([3]);
  expect(app.requests.find(r => r.method === 'session.fork').params.source_title).toBe('Rabbita browser fixture');
  await expect(page.getByRole('button', { name: 'Rabbita browser fixture', exact: true })).toHaveCount(2);
  expect(app.requests.filter(r => r.method === 'agent.start')).toEqual([]);
});

test('a delayed fork cannot replace a newer missing destination', async ({ page }) => {
  const app = await setup(page, false);
  await page.getByRole('button', { name: 'Other conversation', exact: true }).click();
  await expect(page).toHaveURL(/\/chat\/session\/session-other$/);
  await page.locator('.conversation-row[title="session-1"]').click();
  await expect(page).toHaveURL(/\/chat\/session\/session-1$/);
  const pending = Promise.withResolvers();
  let finishFork;
  app.onRpc('session.fork', (_request, next) => {
    finishFork = next;
    return pending.promise;
  });
  await page.getByRole('button', { name: 'Fork from here', exact: true }).first().click();
  await expect.poll(() => app.requests.some(r => r.method === 'session.fork')).toBe(true);
  app.liveSessions = app.liveSessions.filter(row => row.id !== 'session-other');
  app.notify('session.changed', { change: 'deleted', session: 'session-other', workspace: '/workspace' });
  await expect(page.locator('.conversation-row[title="session-other"]')).toHaveCount(0);
  await page.goBack();
  await expect(page).toHaveURL(/\/chat\/session\/session-other$/);
  const unavailable = page.getByText('This destination no longer exists or is no longer attached.');
  await expect(unavailable).toBeVisible();
  pending.resolve(finishFork());
  const fork = page.locator('.conversation-row[title="fork-session"]');
  await expect(fork).toBeVisible();
  await expect(fork).not.toHaveClass(/active/);
  await expect(unavailable).toBeVisible();
  await expect(page).toHaveURL(/\/chat\/session\/session-other$/);
});

test('minimal edit takes the message back and sends the new text in the same conversation', async ({ page }) => {
  const app = await setup(page, true);
  await page.locator('#task').fill('Keep my original draft');
  const original = page.locator('.conversation-row[title="session-1"]');
  const target = page.locator('.msg.user').filter({ hasText: 'Explore another approach.' });
  const editor = page.locator('.message-editor');
  const input = editor.getByRole('textbox', { name: 'Edit message', exact: true });

  // Cancel and Escape restore the original bubble and send nothing.
  for (const escape of [false, true]) {
    await target.getByRole('button', { name: 'Edit message', exact: true }).click();
    await input.fill('Unsent changes');
    if (escape) await input.press('Escape');
    else await editor.getByRole('button', { name: 'Cancel', exact: true }).click();
    await expect(editor).toHaveCount(0);
    await expect(target).toBeVisible();
    await expect(page.locator('#task')).toHaveValue('Keep my original draft');
  }
  expect(retractions(app)).toHaveLength(0);

  await target.getByRole('button', { name: 'Edit message', exact: true }).click();
  await expect(input).toHaveValue('Explore another approach.');
  await expect(input).toBeFocused();
  await input.fill('Try my revised approach.');
  await input.press('End');
  await input.press('Shift+Enter');
  await input.press('x');
  await expect(input).toHaveValue('Try my revised approach.\nx');
  await input.dispatchEvent('keydown', { key: 'Enter', isComposing: true });
  expect(retractions(app)).toHaveLength(0);

  // Use the same Enter-to-send contract as the bottom composer.
  await input.press('Enter');
  await expect.poll(() => starts(app).length).toBe(1);
  const retract = retractions(app);
  expect(retract).toHaveLength(1);
  expect(retract[0].params.command.from_sequence).toBe(4);
  expect(retract[0].params.session).toBe('session-1');
  const start = starts(app)[0];
  expect(start.params.session).toBe('session-1');
  expect(start.params.task).toBe('Try my revised approach.\nx');
  // The retraction is asked for before the new message.
  expect(app.requests.indexOf(retract[0])).toBeLessThan(app.requests.indexOf(start));
  await expect(original).toHaveClass(/active/);
  await expect(page.locator('#task')).toHaveValue('Keep my original draft');
  expect(app.requests.filter(r => ['session.fork', 'session.delete'].includes(r.method))).toHaveLength(0);
});

test('Retract takes a message back and folds it with everything after it', async ({ page }) => {
  const app = await setup(page, true);
  const target = page.locator('.msg.user').filter({ hasText: 'Explore another approach.' });
  await target.getByRole('button', { name: 'Retract message', exact: true }).click();
  await expect.poll(() => retractions(app).length).toBe(1);
  expect(retractions(app)[0].params.command.from_sequence).toBe(4);
  expect(starts(app)).toHaveLength(0);

  // The engine records the retraction in the same session.
  const retraction = event(9, 'retraction', { from_sequence: 4, to_sequence: 8 });
  app.sessionEvents = [...history, retraction];
  app.notify('session.event', { session: 'session-1', session_root: '/workspace/.earthshine', sequence: 9, event: retraction });
  const transcript = page.locator('#transcript');
  const folded = transcript.locator('details').filter({ hasText: 'Retracted' });
  await expect(folded).toHaveCount(1);
  await expect(transcript).toContainText('First answer.');
  await expect(page.locator('.msg.user').filter({ hasText: 'Explore another approach.' })).toHaveCount(0);
  await expect(page.getByText('Still working.', { exact: true })).toBeHidden();
  // Opening the card shows what was taken back.
  await folded.locator('summary').click();
  await expect(folded).toContainText('Explore another approach.');
  await expect(folded).toContainText('Still working.');
  // A retracted message offers no edit.
  await expect(page.getByRole('button', { name: 'Retract message', exact: true })).toHaveCount(1);
});

test('expanding an older message keeps the reader in place while later answers stream', async ({ page }) => {
  const events = [...history];
  for (let turn = 0; turn < 12; turn += 1) {
    const sequence = 9 + turn * 3;
    events.push(event(sequence, 'terminal', { kind: 'finished', message: `Later answer ${turn}` }));
    events.push(event(sequence + 1, 'user', { content: `Later question ${turn}` }));
    events.push(event(sequence + 2, 'assistant', { content: `Later response ${turn}` }));
  }
  const app = await setup(page, true, false, events);
  const transcript = page.locator('#transcript');
  await transcript.evaluate(node => { node.scrollTop = 0; });
  const target = page.locator('.msg.user').filter({ hasText: 'Explore another approach.' });
  await expect(target).toBeInViewport();
  const edit = target.getByRole('button', { name: 'Edit message', exact: true });
  // Settle the entry animation and Playwright's scroll-into-view before
  // measuring: click() can otherwise move the reader before editing begins.
  await edit.click({ trial: true });
  const before = await target.boundingBox();
  await edit.click();
  const editor = page.locator('.message-editor');
  await expect(editor.locator('textarea')).toBeFocused();
  await expect.poll(async () => Math.abs((await editor.boundingBox()).y - before.y)).toBeLessThan(4);
  const streamed = event(45, 'terminal', { kind: 'finished', message: 'New answer while editing' });
  app.sessionEvents = [...events, streamed];
  app.notify('session.event', { session: 'session-1', session_root: '/workspace/.earthshine', sequence: 45, event: streamed });
  await expect(transcript).toContainText('New answer while editing');
  await expect(editor.locator('textarea')).toBeFocused();
  await expect.poll(async () => Math.abs((await editor.boundingBox()).y - before.y)).toBeLessThan(4);
  expect(retractions(app)).toHaveLength(0);
});

test('inline edit preserves image attachments and mention chips on Send', async ({ page }) => {
  const image = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6z1kAAAAASUVORK5CYII=';
  const events = history.map(e => e.sequence === 4 ? event(4, 'user', { content: [
    { type: 'text', text: 'Explain this image.\n\n<user_mentions>\n<file path="src/main.mbt"/>\n</user_mentions>' },
    { type: 'image', media_type: 'image/png', data: image.split(',')[1] },
  ] }) : e);
  const app = await setup(page, true, false, events);
  await page.getByRole('button', { name: 'Edit message', exact: true }).nth(1).click();
  const editor = page.locator('.message-editor');
  await expect(editor.locator('textarea')).toHaveValue('Explain this image.');
  await expect(editor.locator('img')).toHaveAttribute('src', image);
  await expect(editor).toContainText('main.mbt');
  await editor.locator('textarea').fill('Explain the revised image request.');
  await editor.getByRole('button', { name: 'Send', exact: true }).click();
  await expect.poll(() => starts(app)[0]?.params.images).toEqual([image]);
  expect(starts(app)[0].params.task).toContain('<file path="src/main.mbt"/>');
});

test('editing a past message removes only the selected code quote on Send', async ({ page }) => {
  const annotation = (file, quote, comment) => [
    `<annotation file="${file}" lines="2-3">`, '<quote>', quote, '</quote>',
    '<user_comment>', comment, '</user_comment>', '</annotation>',
  ].join('\n');
  const first = annotation('first.mbt', 'first()', 'Keep this comment');
  const second = annotation('second.mbt', 'second()', 'Drop this comment');
  const content = `<user_mentions>\n${first}\n${second}\n</user_mentions>`;
  const events = history.map(e => e.sequence === 4 ? event(4, 'user', { content }) : e);
  const app = await setup(page, true, false, events);
  const edit = page.locator('.msg.user').filter({ hasText: 'first.mbt:2-3' })
    .getByRole('button', { name: 'Edit message', exact: true });
  const editor = page.locator('.message-editor');
  const remove = file => editor.getByRole('button', { name: `Remove ${file}:2-3`, exact: true });
  const send = editor.getByRole('button', { name: 'Send', exact: true });

  await edit.click();
  await remove('first.mbt').click();
  await remove('second.mbt').click();
  await expect(send).toBeDisabled();
  await editor.getByRole('button', { name: 'Cancel', exact: true }).click();
  expect(retractions(app)).toHaveLength(0);

  await edit.click();
  await expect(remove('first.mbt')).toBeVisible();
  await remove('second.mbt').click();
  await editor.locator('textarea').fill('Revised request');
  await send.click();
  await expect.poll(() => starts(app)[0]?.params.task)
    .toBe(`Revised request\n\n<user_mentions>\n${first}\n</user_mentions>`);
});

test('typing and an external run in the same render keep the draft and disable inline editing', async ({ page }) => {
  // Hold rendering, not message handling: both independent state changes must
  // reach the incremental graph before its next read, without timing sleeps.
  await page.addInitScript(() => {
    const frame = window.requestAnimationFrame.bind(window);
    const queued = [];
    window.__holdEditFrame = false;
    window.requestAnimationFrame = callback => frame(time => {
      if (window.__holdEditFrame) queued.push([callback, time]);
      else callback(time);
    });
    window.__releaseEditFrame = () => new Promise(resolve => frame(() => {
      window.__holdEditFrame = false;
      for (const [callback, time] of queued.splice(0)) callback(time);
      resolve();
    }));
  });
  const app = await setup(page, true);
  await page.getByRole('button', { name: 'Edit message', exact: true }).nth(1).click();
  const editor = page.locator('.message-editor');
  await expect(editor.locator('textarea')).toBeVisible();
  const probes = app.requests.filter(request => request.method === 'git.branch').length;
  await page.evaluate(() => { window.__holdEditFrame = true; });
  await editor.locator('textarea').fill('Keep my simultaneous edit');
  app.notify('agent.started', { session: 'session-1', run_id: 'same-frame-edit', session_root: '/workspace/.earthshine', model: 'deepseek-flash', max_steps: 1000 });
  // Started emits a branch probe after installing its running state.
  await expect.poll(() => app.requests.filter(request => request.method === 'git.branch').length).toBeGreaterThan(probes);
  await page.evaluate(() => window.__releaseEditFrame());
  await expect(editor.locator('textarea')).toHaveValue('Keep my simultaneous edit');
  await expect(editor.locator('textarea')).toBeDisabled();
  await expect(editor.getByRole('button', { name: 'Send', exact: true })).toBeDisabled();
  await expect(editor.getByRole('button', { name: 'Cancel', exact: true })).toBeEnabled();
  await editor.getByRole('button', { name: 'Cancel', exact: true }).click();
  await expect(editor).toHaveCount(0);
  expect(app.requests.filter(r => r.method === 'agent.cancel')).toHaveLength(0);
  expect(retractions(app)).toHaveLength(0);
});
