import vm from 'node:vm'; import fs from 'node:fs'; import assert from 'node:assert/strict';
const dir = new URL('.', import.meta.url).pathname;
const engine = fs.readFileSync(dir + '../../App/Resources/engine.js', 'utf8');
const SAMPLE = process.env.SAMPLE_DIST; // dist folder of the genuine package starter
export function runtime(route) {
  const calls = new Map(), store = {}, requests = [], logs = [], parts = []; let n = 1;
  const ctx = vm.createContext({});           // no fetch, timers, URL, DOM... just the language
  ctx.__host = {
    log: (l, m) => logs.push(l + ': ' + m),
    timer: (id, ms) => { setTimeout(() => ctx.PackageEngine.fireTimer(id), ms); },
    storageGet: (k) => store[k], storageSet: (k, v) => { store[k] = v; }, storageRemove: (k) => { delete store[k]; }, storageClear: () => { for (const k in store) delete store[k]; },
    http: (id, j) => { const r = JSON.parse(j); requests.push({ ...r, at: Date.now() });
      setTimeout(() => { let a; try { a = route(r, requests); } catch (e) { a = { error: e.message }; }
        ctx.PackageEngine.finishHttp(id, JSON.stringify({ status: 200, headers: {}, url: r.url, ...(typeof a === 'string' ? { body: a } : a) })); }, 1); },
    part: (id, v) => parts.push({ at: Date.now(), ...JSON.parse(v) }),
    done: (id, ok, v) => ok ? calls.get(id)[0](JSON.parse(v)) : calls.get(id)[1](new Error(v)),
  };
  vm.runInContext(engine, ctx);
  return { store, requests, logs, parts, call: (m, a) => new Promise((y, x) => { const id = n++; calls.set(id, [y, x]); ctx.PackageEngine.call(id, m, JSON.stringify(a)); }) };
}
const movie = { type: 'movie', title: "Movie's ABC", year: 2020, ids: { imdb: 'tt1111111' } };
const episode = { type: 'episode', title: 'Show ABC', year: 2019, season: 2, episode: 6, showIds: { imdb: 'tt22' } };
let ok = 0, bad = 0;
const test = async (name, f) => { try { await f(); ok++; console.log('OK   ' + name); } catch (e) { bad++; console.log('FEL  ' + name + '\n     ' + (e.stack || e).split('\n').slice(0, 6).join('\n     ')); } };

if (SAMPLE) {
  const read = (f) => fs.readFileSync(`${SAMPLE}/${f}`, 'utf8');
  await test('original: vendor and manifest recognised', async () => {
    const r = runtime(() => '');
    const v = await r.call('classify', { text: read('manifest.vendor.json') });
    assert.equal(v.kind, 'vendor'); assert.equal(v.packages[0].manifest, 'https://example.com/manifest.json');
    assert.equal((await r.call('classify', { text: read('manifest.json') })).type, 'kosmos');
    assert.equal((await r.call('classify', { text: read('express.json') })).kind, 'express');
  });
  await test('original: Kosmos sample runs, http + storage', async () => {
    const r = runtime(() => '{"url":"https://httpbin.org/get"}');
    assert.deepEqual((await r.call('load', { type: 'kosmos', text: read('index.js') })).providers, ['SampleProvider']);
    for (const q of [movie, episode, { ...episode, type: 'season' }]) {
      const { reports } = await r.call('search', q);
      assert.equal(reports[0].error, undefined); assert.equal(reports[0].sources[0].name, 'BigBuckBunny.mp4');
    }
    assert.equal(r.store.token, 'token-https://httpbin.org/get');
  });
  await test('original: Express sample, HTML with sub page + JSON with token', async () => {
    let limited = false;
    const r = runtime((q) => {
      const u = q.url;
      if (u.includes('get_token')) return '{"token":"abc"}';
      if (u.startsWith('https://some-provider2.org/api?mode')) {
        if (!limited) { limited = true; return { status: 429, body: '' }; }
        return JSON.stringify({ torrent_results: [{ download: 'magnet:?xt=urn:btih:AAA', title: 'Movie ABC 2020 1080p', seeders: 100, leechers: 90, size: 1500 }] });
      }
      if (u.includes('/search/')) return '<table><tbody><tr><td><a href="#">i</a><a href="t/1">Movie &amp; ABC 2160p</a></td><td class="seeds">1,204</td><td class="leeches">7</td><td class="size">1.4 GB<span>x</span></td></tr></tbody></table>';
      if (u.endsWith('/t/1')) return '<a href="magnet:?xt=urn:btih:BBB&amp;dn=x">m</a>';
      return { status: 404, body: '' };
    });
    await r.call('load', { type: 'express', text: read('express.json') });
    const { reports: [a, b] } = await r.call('search', movie);
    assert.deepEqual(r.parts.map((p) => p.provider).sort(), [a.provider, b.provider].sort());
    assert.ok(r.parts[1].at > r.parts[0].at, 'the quick origin is not held back by the slow one');
    assert.equal(a.error, undefined); assert.equal(b.error, undefined);
    assert.deepEqual(a.sources[0], { provider: 'Provider 1', url: 'magnet:?xt=urn:btih:BBB&dn=x', name: 'Movie & ABC 2160p', quality: '4K', kind: 'magnet', size: 1503238554, seeders: 1204, peers: 7 });
    assert.equal(b.sources[0].seeders, 100); assert.equal(b.sources[0].quality, '1080p');
    const urls = r.requests.map((x) => x.url);
    assert.ok(urls.includes('https://www.some-provider.com/search/Movies%20ABC%202020/Movies/1/'), urls.join('\n'));
    assert.ok(urls.includes('https://some-provider2.org/api?mode=search&search_imdb=tt1111111&category=movies&token=abc'));
    await r.call('search', episode);
    assert.ok(r.requests.some((x) => x.url.endsWith('/Show%20ABC%20s02e06/TV/1/')));
    assert.equal(r.requests.filter((x) => x.url.includes('get_token')).length, 1);
  });
}
await test('docs: json ops, playback size, hash, direct host', async () => {
  const f = { results: 'items', hash: 'infoHash', title: 'n', size: 'info', 'size:ops': [{ name: 'regex', params: ['📦\\s*([\\d.]+\\s*(?:MB|GB|TB))'] }],
    playbackFileName: 'info', 'playbackFileName:ops': [{ name: 'regex', params: ['📄\\s*(.+)$'] }], playbackFileSize: 'info', 'playbackFileSize:ops': [{ name: 'regex', params: ['💾\\s*([\\d.]+\\s*(?:MB|GB|TB))'] }] };
  const base = { base_url: 'https://x.test/', movie: { query: '{query}', keywords: '{imdbId}' } };
  const pkg = { a: { ...base, json_format: f }, b: { ...base, base_url: 'https://y.test/', json_format: { results: '$.d[0].r', url: 'u', host: 'u', 'host:ops': [{ name: 'regex', params: ['(?i)HTTPS://([^/]+)'] }], title: 't' } }, off: { ...base, enabled: false } };
  const r = runtime((q) => q.url.includes('x.test') ? JSON.stringify({ items: [{ infoHash: 'hh', info: '💾 42 GB 📦 294 GB\n📄 Show.S01E08.mkv' }] }) : '{"d":[{"r":[{"u":"https://cdn.y.test/f.mp4","t":"F"}]}]}');
  assert.deepEqual((await r.call('load', { type: 'express', text: JSON.stringify(pkg) })).providers, ['a', 'b']);
  const { reports: [a, b] } = await r.call('search', movie);
  assert.equal(a.sources[0].name, 'Show.S01E08.mkv'); assert.equal(a.sources[0].size, 42 * 1024 ** 3); assert.match(a.sources[0].url, /btih:hh/);
  assert.equal(b.sources[0].host, 'cdn.y.test'); assert.equal(b.sources[0].kind, 'direct');
});
await test('one broken provider does not stop the others', async () => {
  const b = { movie: { query: '{query}', keywords: '{title}' }, json_format: { results: 'r', url: 'u' } };
  const r = runtime((q) => { if (q.url.includes('dead')) throw new Error('offline'); return q.url.includes('/500') ? { status: 500, body: 'x' } : '{"r":[{"u":"magnet:?1"}]}'; });
  await r.call('load', { type: 'express', text: JSON.stringify({ a: { ...b, base_url: 'https://dead/' }, b: { ...b, base_url: 'https://h/500/' }, c: { ...b, base_url: 'https://ok/' } }) });
  const { reports } = await r.call('search', movie);
  assert.equal(reports[0].error, 'offline'); assert.match(reports[1].error, /500/); assert.equal(reports[2].sources.length, 1);
});
await test('axios features used by packages: params, headers, post, timers, arraybuffer, URL', async () => {
  const code = `module.exports.providerPackage={createProviderMetadata:async()=>[{name:'p',movie:true}],createProvider:async()=>({searchMovie:async()=>{
    const h=env.http.create();h.defaults.headers.common['X-A']='1';h.interceptors.request.use(c=>{c.headers['X-B']='2';return c});
    await new Promise(r=>setTimeout(r,5));
    const p=await h.post('https://z.test/p',{a:1},{params:{q:'å b'}});const b=await h.get('/bin',{baseURL:'https://z.test',responseType:'arraybuffer'});
    let st;try{await h.get('https://z.test/404')}catch(e){st=e.response.status}
    return [{url:new URL('/v.mp4','https://z.test/x').href,name:[p.data.ok,b.data.byteLength,st,typeof fetch].join()}]}})}`;
  const r = runtime((q) => q.url.endsWith('/404') ? { status: 404 } : q.binary ? { base64: 'AQID' } : '{"ok":true}');
  await r.call('load', { type: 'kosmos', text: code });
  const { reports: [x] } = await r.call('search', movie);
  assert.equal(x.error, undefined); assert.equal(x.sources[0].name, 'true,3,404,undefined'); assert.equal(x.sources[0].url, 'https://z.test/v.mp4');
  const p = r.requests[0]; assert.equal(p.method, 'POST'); assert.equal(p.body, '{"a":1}'); assert.equal(p.headers['X-A'], '1'); assert.equal(p.headers['X-B'], '2'); assert.match(p.url, /q=%C3%A5\+b/);
});
await test('sample package: Internet Archive response shape', async () => {
  const r = runtime((q) => q.url.includes('advancedsearch') ? '{"response":{"docs":[{"identifier":"night"}]}}' : '{"files":[{"name":"a b.mp4","size":"1048576","height":"480"},{"name":"x.txt"}]}');
  const code = fs.readFileSync(dir + 'sample-package.js', 'utf8');
  assert.equal((await r.call('classify', { text: code })).kind, 'kosmos');
  await r.call('load', { type: 'kosmos', text: code });
  const { reports: [x] } = await r.call('search', movie);
  assert.equal(x.sources[0].url, 'https://archive.org/download/night/a%20b.mp4'); assert.equal(x.sources[0].kind, 'direct'); assert.equal(x.sources[0].quality, '480p');
});
await test('managed accounts: injected only on allowed domains, usable in templates', async () => {
  const b = { movie: { query: '?q={query}&k={managedAccounts.u.token}', keywords: '{title}' }, json_format: { results: 'r', url: 'u' } };
  const accounts = { u: { token: 'T&1', allowedDomains: ['good.test'], inject: { headers: { 'X-Api-Key': '{managedAccounts.u.token}' }, query: { apikey: '{managedAccounts.u.token}' } } } };
  const r = runtime(() => '{"r":[]}');
  await r.call('load', { type: 'express', text: JSON.stringify({ a: { ...b, base_url: 'https://api.good.test/' }, b: { ...b, base_url: 'https://notgood.test/' } }), accounts });
  await r.call('search', movie);
  const [g, n] = ['api.good', 'notgood'].map((h) => r.requests.find((x) => x.url.includes(h)));
  assert.equal(g.headers['X-Api-Key'], 'T&1'); assert.match(g.url, /k=T%261&apikey=T%261/); assert.equal(n.headers['X-Api-Key'], undefined); assert.ok(!n.url.includes('apikey'));
  const m = await r.call('classify', { text: JSON.stringify({ id: 'i', name: 'n', version: 1, url: 'https://x', type: 'express', accounts: [{ alias: 'u', branding: { name: 'U' }, auth: { type: 'token' } }] }) });
  assert.equal(m.accounts[0].type, 'token');
});
await test('an episode also looks for season packs, one failing does not hide the other', async () => {
  const code = (bad) => `module.exports.providerPackage={createProviderMetadata:async()=>[{name:'p',season:true}],createProvider:async()=>({searchEpisode:async()=>{${bad ? "throw new Error('x')" : "return [{url:'magnet:?a',name:'E'}]"}},searchSeason:async(s)=>[{url:'magnet:?b'+s.seasonNumber,name:env.app.jwtToken+'S'}]})}`;
  for (const bad of [false, true]) {
    const r = runtime(() => '');
    assert.equal((await r.call('load', { type: 'kosmos', text: code(bad) })).needsAppToken, true);
    const { reports: [x] } = await r.call('search', episode);
    assert.equal(x.error, undefined); assert.deepEqual(x.sources.map((s) => s.name), bad ? ['S'] : ['E', 'S']);
  }
});
await test('clear errors for old or wrong files', async () => {
  const r = runtime(() => '');
  await assert.rejects(r.call('classify', { text: '<html>hej' }), /neither/);
  await assert.rejects(r.call('load', { type: 'kosmos', text: 'var x=1' }), /providerPackage is missing/);
});
console.log(`\n${ok} klarade, ${bad} fel`); process.exit(bad ? 1 : 0);
