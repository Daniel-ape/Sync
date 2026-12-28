// Express packages: JSON rules, as described in docs/express.md and docs/json_ops.md of the public package starter.
import { parseHTML } from 'linkedom';
import { createHttp } from './http.js';
import { sleep, parseSize, parseCount } from './util.js';

const MAX_SUBPAGES = 10;
const pad = (n) => String(n).padStart(2, '0');

export function variables(q, title) {
  const ids = q.ids || {}, show = q.showIds || q.ids || {};
  const v = {
    title, titleFirstLetter: title.charAt(0), year: q.year,
    imdbId: ids.imdb, tmdbId: ids.tmdb, tvdbId: ids.tvdb, traktId: ids.trakt,
    showImdbId: show.imdb, showTmdbId: show.tmdb, showTvdbId: show.tvdb, showTraktId: show.trakt,
    season: q.season, episode: q.episode, absoluteNumber: q.absoluteNumber,
  };
  if (q.season != null) v.seasonCode = 's' + pad(q.season);
  if (q.season != null && q.episode != null) v.episodeCode = `s${pad(q.season)}e${pad(q.episode)}`;
  return v;
}

export function fill(template, vars, encode) {
  return String(template).replace(/\{([\w.]+)\}/g, (all, key) => {
    let k = key;
    if (!(k in vars) && k.startsWith('title.')) k = 'title';
    if (!(k in vars)) return all;
    const val = vars[k] ?? '';
    return encode ? encodeURIComponent(val) : String(val);
  });
}

export function path(obj, p) {
  if (p == null) return undefined;
  let cur = obj;
  for (const key of String(p).replace(/^\$\.?/, '').replace(/\[['"]?([^\]'"]+)['"]?\]/g, '.$1').split('.').filter(Boolean)) {
    if (cur == null) return undefined;
    cur = cur[key];
  }
  return cur;
}

/** Kotlin/JVM regex to JavaScript: only leading inline flags differ in practice. */
function jvmRegex(src) {
  let flags = '';
  const s = src.replace(/^\(\?([a-z]+)\)/, (_, f) => { for (const c of f) if ('ims'.includes(c)) flags += c; return ''; });
  try { return new RegExp(s, flags + 'u'); } catch { return new RegExp(s, flags); }
}

export function field(row, format, name) {
  if (format[name] == null) return undefined;
  let v = path(row, format[name]);
  for (const op of format[`${name}:ops`] || []) {
    try {
      if (op.name !== 'regex') throw new Error(`unknown operation ${op.name}`);
      const m = String(v).match(jvmRegex(op.params[0]));
      if (m) v = m[1] ?? m[0];
    } catch (e) { console.warn(`ops for ${name}: ${e.message}`); }
  }
  return v;
}

export class ExpressProvider {
  constructor(key, cfg, accounts = {}) {
    this.cfg = cfg;
    this.accounts = accounts;
    this.name = cfg.name || key;
    this.http = createHttp();
    this.queue = Promise.resolve();
    this.token = null;
  }
  supports(type) { return !!this.cfg[type]?.query; }

  /** One request at a time, spaced out as the package asks, with one retry on "too many requests". */
  get(url, asText) {
    const wait = this.cfg.time_to_wait_between_each_request_ms || 0;
    const auth = this.injected(url);
    const run = async () => {
      const go = () => this.http.get(url, { headers: auth.headers, params: auth.query, responseType: asText ? 'text' : 'json', transformResponse: asText ? [(d) => d] : undefined });
      try { return (await go()).data; }
      catch (e) {
        if (e.response?.status !== 429) throw e;
        await sleep(this.cfg.time_to_wait_on_too_many_request_ms || 3000);
        return (await go()).data;
      } finally { if (wait) await sleep(wait); }
    };
    const p = this.queue.then(run);
    this.queue = p.catch(() => {});
    return p;
  }

  /** {managedAccounts.alias.token} and friends, for use in templates. */
  accountVars() {
    const v = {};
    for (const [alias, a] of Object.entries(this.accounts)) {
      const basicToken = btoa(unescape(encodeURIComponent(`${a.username || ''}:${a.password || ''}`)));
      for (const [k, val] of Object.entries({ token: a.token, username: a.username, password: a.password, basicToken })) v[`managedAccounts.${alias}.${k}`] = val;
    }
    return v;
  }
  /** Credentials are only added for the domains the package declared, and their subdomains. */
  injected(url) {
    const headers = {}, query = {}, host = new URL(url).hostname.toLowerCase(), vars = this.accountVars();
    for (const a of Object.values(this.accounts)) {
      if (!(a.allowedDomains || []).some((d) => host === d.toLowerCase() || host.endsWith('.' + d.toLowerCase()))) continue;
      for (const [k, t] of Object.entries(a.inject?.headers || {})) headers[k] = fill(t, vars, false);
      for (const [k, t] of Object.entries(a.inject?.query || {})) query[k] = fill(t, vars, false);
    }
    return { headers, query };
  }

  async getToken() {
    const t = this.cfg.token;
    if (!t) return undefined;
    if (this.token && this.token.until > Date.now()) return this.token.value;
    const data = await this.get(this.cfg.base_url + t.query, false);
    const value = path(data, t.token_format?.token ?? 'token');
    if (!value) throw new Error('the source gave no token');
    this.token = { value, until: Date.now() + (t.token_validity_time_ms || 600000) };
    return value;
  }

  async search(q) {
    const { cfg } = this, rule = cfg[q.type];
    let title = q.title;
    for (const [a, b] of Object.entries(cfg.title_replacement || {})) title = title.split(a).join(b);
    const vars = variables(q, title);
    const keywords = fill(rule.keywords ?? '{title}', vars, false).trim();
    if (!keywords) throw new Error(`the source needs details that are missing: ${rule.keywords}`);
    const token = await this.getToken();
    const url = cfg.base_url + fill(rule.query, { ...this.accountVars(), ...vars, query: keywords, token }, true);
    const html = !!cfg.html_parser;
    const data = await this.get(url, html || cfg.response_type === 'text');
    return html ? this.fromHtml(data) : this.fromJson(typeof data === 'string' ? JSON.parse(data) : data);
  }

  fromJson(data) {
    const f = this.cfg.json_format;
    if (!f) throw new Error('the package has no json_format');
    const rows = f.results ? path(data, f.results) : data;
    if (!Array.isArray(rows)) return [];
    return rows.map((row) => {
      const get = (n) => field(row, f, n);
      const title = get('title'), file = get('playbackFileName'), hash = get('hash'), host = get('host');
      let url = get('url');
      if (!url && hash) url = `magnet:?xt=urn:btih:${hash}&dn=${encodeURIComponent(title || file || '')}`;
      return { url, name: file || title, sizeInBytes: parseSize(get('playbackFileSize')) ?? parseSize(get('size')),
        seeders: parseCount(get('seeds')), peers: parseCount(get('peers')), host, resolved: !!host };
    });
  }

  async fromHtml(text) {
    const p = this.cfg.html_parser;
    const { document: doc } = parseHTML(/<html/i.test(text) ? text : `<html><body>${text}</body></html>`);
    const fns = {};
    for (const [k, expr] of Object.entries(p)) if (typeof expr === 'string') fns[k] = new Function('doc', 'row', `return (${expr})`);
    const out = [];
    for (const row of Array.from(fns.row(doc, null) || [])) {
      const get = (k) => { try { const v = fns[k]?.(doc, row); return typeof v === 'string' ? v.trim() : v; } catch { return undefined; } };
      const url = get('url'), title = get('title');
      if (!url || !title) continue; // header and advert rows
      out.push({ url, name: parseHTML(`<html><body>${title}</body></html>`).document.body.textContent.trim(),
        sizeInBytes: parseSize(get('size')), seeders: parseCount(get('seeds')), peers: parseCount(get('peers')) });
    }
    if (!this.cfg.source_is_in_sub_page) return out;
    const found = [];
    for (const item of out.slice(0, MAX_SUBPAGES)) {
      try {
        const page = await this.get(item.url, true);
        const link = page.match(/magnet:\?[^"'<>\s]+/i);
        if (link) found.push({ ...item, url: link[0].replace(/&amp;/g, '&') });
      } catch (e) { console.warn(`${this.name}: undersida misslyckades: ${e.message}`); }
    }
    return found;
  }
}

export function loadExpress(json, accounts) {
  return Object.entries(json)
    .filter(([k, v]) => !k.startsWith('_') && v && typeof v === 'object' && v.base_url && v.enabled !== false)
    .map(([k, v]) => new ExpressProvider(k, v, accounts));
}
