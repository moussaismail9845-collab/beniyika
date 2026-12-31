const { readFileSync } = require('node:fs');
const { runInNewContext } = require('node:vm');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const script = readFileSync(new URL('../../web/pwa_install.js', 'file://' + __filename), 'utf8');

function browser({ standalone = false, iosStandalone = false } = {}) {
  const events = {};
  const display = {
    matches: standalone,
    addEventListener: (event, callback) => events['media:' + event] = callback,
  };
  const window = {
    matchMedia: () => display,
    addEventListener: (event, callback) => events[event] = callback,
  };
  runInNewContext(script, {
    window, navigator: { standalone: iosStandalone }, console: { warn() {} },
  });
  return { window, events, display };
}
test('manual fallback when prompt is unavailable', async () => {
  const { window } = browser();
  assert.equal(window.isPwaInstalled(), false);
  assert.equal(await window.triggerPwaInstall(), 'unavailable');
});
test('acceptance uses native prompt only once and updates installed state', async () => {
  const { window, events } = browser();
  let prevented = false, promptCalls = 0, changes = 0;
  const unsubscribe = window.watchPwaInstalled(() => changes++);
  events.beforeinstallprompt({
    preventDefault() { prevented = true; },
    async prompt() { promptCalls++; },
    userChoice: Promise.resolve({ outcome: 'accepted' }),
  });
  assert.equal(prevented, true);
  assert.equal(await window.triggerPwaInstall(), 'installed');
  assert.equal(await window.triggerPwaInstall(), 'installed');
  assert.equal(promptCalls, 1);
  assert.equal(changes, 1);
  unsubscribe();
  events.appinstalled();
  assert.equal(changes, 1);
});
test('dismissed prompt is consumed; next click uses manual fallback', async () => {
  const { window, events } = browser();
  events.beforeinstallprompt({
    preventDefault() {},
    async prompt() {},
    userChoice: Promise.resolve({ outcome: 'dismissed' }),
  });
  assert.equal(await window.triggerPwaInstall(), 'dismissed');
  assert.equal(await window.triggerPwaInstall(), 'unavailable');
});
test('standalone and iOS installed sessions hide the action', async () => {
  for (const params of [{ standalone: true }, { iosStandalone: true }]) {
    const { window } = browser(params);
    assert.equal(window.isPwaInstalled(), true);
    assert.equal(await window.triggerPwaInstall(), 'installed');
  }
});
test('browser-menu installation triggers subscribers', () => {
  const { window, events } = browser();
  let changes = 0;
  window.watchPwaInstalled(() => changes++);
  events.appinstalled();
  assert.equal(changes, 1);
  assert.equal(window.isPwaInstalled(), true);
});
