const shellCache = 'beni-yika-shell-v1';
const shellFiles = [
  'index.html',
  'manifest.json',
  'flutter_bootstrap.js',
  'flutter.js',
  'main.dart.js',
  'favicon.png',
  'icons/Icon-192.png',
  'icons/Icon-512.png',
  'icons/Icon-maskable-192.png',
  'icons/Icon-maskable-512.png',
];

const shellUrl = (path) => new URL(path, self.registration.scope).href;
const shellFilesSet = new Set(shellFiles);

function isStaticAppAsset(url) {
  const scopePath = new URL(self.registration.scope).pathname;
  if (!url.pathname.startsWith(scopePath)) return false;
  const path = url.pathname.slice(scopePath.length);
  return (
    shellFilesSet.has(path) ||
    path.startsWith('assets/') ||
    path.startsWith('canvaskit/') ||
    path.startsWith('icons/')
  );
}

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(shellCache)
      .then((cache) =>
        cache.addAll(
          shellFiles.map((path) => new Request(shellUrl(path), {cache: 'reload'})),
        ),
      )
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((key) => key.startsWith('beni-yika-shell-') && key !== shellCache)
            .map((key) => caches.delete(key)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || url.origin !== self.location.origin) return;

  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request)
        .catch(async () => {
          const cached = await caches.match(request);
          return cached ?? (await caches.match(shellUrl('index.html')));
        }),
    );
    return;
  }

  if (!isStaticAppAsset(url)) return;

  const unqueriedUrl = new URL(request.url);
  unqueriedUrl.search = '';
  const cached = caches.match(request).then(
    (response) => response ?? caches.match(unqueriedUrl.href),
  );
  const network = fetch(request)
    .then(async (response) => {
      if (response.ok && response.type === 'basic') {
        const cache = await caches.open(shellCache);
        await cache.put(request, response.clone());
      }
      return response;
    })
    .catch(() => null);
  event.waitUntil(network.then(() => undefined));
  event.respondWith(
    cached.then(
      (response) =>
        response ??
        network.then(
          (resource) =>
            resource ??
            new Response('Offline resource is not cached.', {
              status: 503,
              headers: {'Content-Type': 'text/plain'},
            }),
        ),
    ),
  );
});
