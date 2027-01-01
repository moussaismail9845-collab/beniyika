const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const read = file => fs.readFileSync(path.join(__dirname,'../../web',file),'utf8');
const site = 'https://moussaismail9845-collab.github.io/beniyika/';

test('Launcher keeps its installed URL and OtoWashio name', () => {
  const manifest = JSON.parse(read('manifest.json'));
  assert.equal(manifest.short_name, 'OtoWashio');
  assert.ok(manifest.name.startsWith('OtoWashio'));
  assert.equal(new URL(manifest.start_url,site).href,site);
  for (const icon of manifest.icons) assert.ok(read(icon.src).length);
});

test('Public sitemap contains only the app and localized information pages', () => {
  const urls = [...read('sitemap.xml').matchAll(/<loc>([^<]+)<\/loc>/g)].map(m=>m[1]);
  assert.deepEqual(urls.sort(), [site,site+'ar/',site+'tr/']);
  for (const url of urls) {
    const html=read(url.slice(site.length)+'index.html');
    assert.match(html,/<title>[^<]*OtoWashio/);
    assert.ok(html.includes('rel="canonical" href="'+url+'"'));
    if (url!==site) {
      assert.match(html,/<a class="button" href="\.\.\/"/);
      assert.ok(html.includes('hreflang="ar" href="'+site+'ar/"'));
      assert.ok(html.includes('hreflang="tr" href="'+site+'tr/"'));
    }
  }
});
