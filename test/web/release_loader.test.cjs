const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const loader = fs.readFileSync(path.join(__dirname, '../../web/release_loader.js'), 'utf8');
async function run(response) {
  const loaded = [];
  const requests = [];
  const document = {
    baseURI: 'https://example.test/beniyika/',
    createElement: () => ({}),
    body: {appendChild: (script) => loaded.push(script)},
  };
  vm.runInNewContext(loader, {
    document, URL, AbortController, setTimeout, clearTimeout,
    fetch: async (url, options) => {
      requests.push({url: String(url), options});
      if (response instanceof Error) throw response;
      return {ok: true, json: async () => response};
    },
  });
  await new Promise(resolve => setImmediate(resolve));
  return {loaded, requests};
}
test('fresh release URL selects its versioned bootstrap', async () => {
  const release = 'flutter_bootstrap.' + 'a'.repeat(40) + '.js';
  const {loaded, requests} = await run({bootstrap: release});
  assert.equal(loaded.length, 1);
  assert.equal(loaded[0].src, 'https://example.test/beniyika/' + release);
  assert.equal(requests[0].options.cache, 'no-store');
  assert.match(requests[0].url, /release\.json\?t=/);
  loaded[0].onerror();
  assert.equal(loaded[1].src, 'https://example.test/beniyika/flutter_bootstrap.js');
});
test('invalid release name and connection failure use the local fallback', async () => {
  for (const response of [{bootstrap: 'https://other.test/evil.js'}, new Error('offline')]) {
    const {loaded} = await run(response);
    assert.equal(loaded.length, 1);
    assert.equal(loaded[0].src, 'https://example.test/beniyika/flutter_bootstrap.js');
  }
});
