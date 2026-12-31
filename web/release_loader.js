(() => {
  const fallback = 'flutter_bootstrap.js';
  function load(path) {
    const script = document.createElement('script');
    script.src = new URL(path, document.baseURI).href;
    script.async = true;
    if (path !== fallback) script.onerror = () => load(fallback);
    document.body.appendChild(script);
  }
  // GitHub Pages can cache index.html itself; once this loader is installed,
  // even a cached page checks a small current-release manifest on each open.
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 4000);
  fetch(new URL('release.json?t=' + Date.now(), document.baseURI), {
    cache: 'no-store', signal: controller.signal,
  }).then(response => {
    if (!response.ok) throw new Error('release unavailable');
    return response.json();
  }).then(release => {
    const name = release.bootstrap;
    return typeof name === 'string' && /^flutter_bootstrap\.[0-9a-f]{40}\.js$/.test(name) ? name : fallback;
  }).catch(() => fallback).then(name => {
    clearTimeout(timeout);
    load(name);
  });
})();
