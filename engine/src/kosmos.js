// Kosmos packages: JavaScript that exports a "providerPackage" object (see core/types in the public package starter).
import { createHttp } from './http.js';

const SourceTypes = { FREE_HOSTER: '1', PREMIUM_HOSTER: '2', HOSTER: '3', TORRENT: '4', DIRECT: '5' };

const storage = {
  getItem: (k) => __host.storageGet(String(k)) ?? null,
  setItem: (k, v) => __host.storageSet(String(k), String(v)),
  removeItem: (k) => __host.storageRemove(String(k)),
  clear: () => __host.storageClear(),
};

function media(q) {
  const titles = (t, original) => ({ main: { title: t }, original: { title: original || t }, alternate: (q.alternateTitles || []).map((title) => ({ title })) });
  const release = q.year ? Math.floor(Date.UTC(q.year, 0, 1) / 1000) : undefined;
  if (q.type === 'movie') return { ids: q.ids || {}, titles: titles(q.title, q.originalTitle), release, standard: true, anime: false };
  const show = { ids: q.showIds || q.ids || {}, titles: titles(q.title, q.originalTitle), release, standard: true, anime: false };
  const part = { ids: q.showIds ? q.ids || {} : {}, titles: titles(q.episodeTitle || q.title), seasonNumber: q.season, show };
  return q.type === 'season' ? part : { ...part, episodeNumber: q.episode };
}

class KosmosProvider {
  constructor(pkg, meta) { this.pkg = pkg; this.meta = meta; this.name = meta.name; }
  supports(type) { return this.meta[type] !== false && (this.meta[type] === true || type === 'movie' || type === 'episode'); }
  async search(q) {
    this.impl ??= await this.pkg.createProvider(this.meta);
    const method = { movie: 'searchMovie', episode: 'searchEpisode', season: 'searchSeason' }[q.type];
    return (await this.impl[method](media(q))) || [];
  }
}

export async function loadKosmos(code) {
  // jwtToken is signed by Syncler's own app. It is left empty on purpose: this app must not pose as Syncler.
  const env = { http: { create: createHttp }, storage, app: { jwtToken: '' } };
  Object.assign(globalThis, { env, global: globalThis, self: globalThis });
  const module = { exports: {} };
  const require = (name) => {
    if (name === 'package-sdk') return { SourceTypes, testEnv: env };
    throw new Error(`module "${name}" does not exist`);
  };
  new Function('module', 'exports', 'require', 'env', code)(module, module.exports, require, env);
  const e = module.exports;
  const pkg = e.providerPackage || e['provider-package']?.providerPackage || globalThis['provider-package']?.providerPackage;
  if (typeof pkg?.createProviderMetadata !== 'function') throw new Error('the package does not follow the current Kosmos format (providerPackage is missing)');
  return (await pkg.createProviderMetadata()).map((m) => new KosmosProvider(pkg, m));
}
