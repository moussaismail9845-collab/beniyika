// Generated per release by prepare_web_release.py. Only public build files.
const scope = self.registration.scope;
const prefix = 'otowashio-shell:' + scope + ':';
const version = '__REVISION__';
const files = __PUBLIC_ASSETS__;
const key = prefix + version;
const url = name => new URL(name, scope).href;
self.addEventListener('install', event => {
  event.waitUntil((async () => {
    const store = await caches.open(key);
    const entries = Object.entries(files);
    // Bound memory on mobile. A failed install cannot replace a working worker.
    async function download() {
      while (entries.length) {
        const [name, expected] = entries.shift();
        const response = await fetch(url(name), {
          credentials: 'omit', cache: 'no-store', redirect: 'error',
          integrity: 'sha256-' + expected,
        });
        if (!response.ok || response.type !== 'basic') throw Error('Unavailable static file');
        await store.put(url(name), response);
      }
    }
    await Promise.all(Array.from({length: 4}, download));
  })());
});
self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    for (const id of await caches.keys()) {
      if (id.startsWith(prefix) && id !== key) await caches.delete(id);
    }
    await self.clients.claim();
  })());
});
self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET' || !request.url.startsWith(scope) ||
      request.headers.has('authorization') || request.headers.has('range')) return;
  const target = new URL(request.url);
  let name = target.pathname.slice(new URL(scope).pathname.length);
  if (request.mode === 'navigate' && (name === '' || name === 'ar/' || name === 'tr/')) name += 'index.html';
  if (!Object.hasOwn(files, name)) return;
  // Never persist the navigation URL, including booking, tracking or recovery parameters.
  // Preserve a complete single revision until the old windows have closed.
  event.respondWith((async () => {
    const saved = await (await caches.open(key)).match(url(name));
    return saved || fetch(request);
  })());
});
