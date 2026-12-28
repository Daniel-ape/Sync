import { fireTimer } from './prelude.js';
import 'core-js/web/url';
import 'core-js/web/url-search-params';
import 'core-js/stable/atob';
import 'core-js/stable/btoa';
import { finishHttp } from './http.js';
import { loadExpress } from './express.js';
import { loadKosmos } from './kosmos.js';
import { normalize, withTimeout } from './util.js';

const PROVIDER_TIMEOUT = 30000;
const LOAD_TIMEOUT = 45000;
let providers = [];

const api = {
  /** What did the person paste: a vendor list, a package manifest, or the package itself? */
  classify({ text }) {
    let j;
    try { j = JSON.parse(text); } catch {
      if (/providerPackage/.test(text)) return { kind: 'kosmos' };
      throw new Error('länken leder varken till en vendor-lista eller ett paket');
    }
    if (Array.isArray(j.packages)) return { kind: 'vendor', name: j.name || 'Vendor', packages: j.packages.map((p) => ({ manifest: p.manifest, description: p.description || '' })).filter((p) => p.manifest) };
    if (j.url && (j.type === 'kosmos' || j.type === 'express')) return { kind: 'manifest', name: j.name || j.id, id: j.id, version: Number(j.version) || 0, type: j.type, url: j.url, accounts: (j.accounts || []).filter((a) => a.alias && a.auth).map((a) => ({
        alias: a.alias, name: a.branding?.name || a.alias, website: a.branding?.website || '', type: a.auth.type === 'basic' ? 'basic' : 'token',
        allowedDomains: a.auth.allowedDomains || [], inject: { headers: a.auth.inject?.headers || {}, query: a.auth.inject?.query || {} } })) };
    if (Object.values(j).some((v) => v?.base_url)) return { kind: 'express', name: j._manifest?.name };
    throw new Error('okänt format på filen');
  },
  async load({ type, text, accounts }) {
    providers = type === 'express' ? loadExpress(JSON.parse(text), accounts) : await withTimeout(loadKosmos(text), LOAD_TIMEOUT, 'Paketet');
    if (!providers.length) throw new Error('paketet innehåller inga aktiva källor');
    return { providers: providers.map((p) => p.name), needsAppToken: type === 'kosmos' && /jwtToken/.test(text) };
  },
  /** `part` gets each report the moment it is ready. The answer holds them all. */
  async search(q, part) {
    // A whole season is also a source for one episode. The right file is picked later.
    const kinds = q.type === 'episode' ? ['episode', 'season'] : [q.type];
    const active = providers.filter((p) => kinds.some((k) => p.supports(k)));
    const ask = async (p) => {
      const start = Date.now();
      try {
        const tries = await Promise.allSettled(kinds.filter((k) => p.supports(k)).map((type) => withTimeout(Promise.resolve().then(() => p.search({ ...q, type })), PROVIDER_TIMEOUT, p.name)));
        const failed = tries.filter((t) => t.status === 'rejected');
        if (failed.length === tries.length) throw failed[0].reason;
        const raw = tries.flatMap((t) => (t.status === 'fulfilled' ? t.value : []));
        const seen = new Set();
        const sources = raw.map((s) => normalize(s, p.name)).filter((s) => s && !seen.has(s.url) && seen.add(s.url));
        return { provider: p.name, ms: Date.now() - start, dropped: raw.length - sources.length, sources };
      } catch (e) {
        return { provider: p.name, ms: Date.now() - start, dropped: 0, sources: [], error: String(e?.message || e) };
      }
    };
    return { reports: await Promise.all(active.map(async (p) => { const r = await ask(p); part(r); return r; })) };
  },
};

globalThis.PackageEngine = {
  fireTimer, finishHttp,
  call(id, method, json) {
    Promise.resolve().then(() => api[method](JSON.parse(json), (r) => __host.part?.(id, JSON.stringify(r))))
      .then((r) => __host.done(id, true, JSON.stringify(r)), (e) => __host.done(id, false, String(e?.message || e)));
  },
};
