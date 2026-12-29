export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export function withTimeout(promise, ms, what) {
  let t;
  return Promise.race([promise, new Promise((_, no) => { t = setTimeout(() => no(new Error(`${what} did not answer within ${ms / 1000} s`)), ms); })])
    .finally(() => clearTimeout(t));
}

export function parseSize(v) {
  if (v == null || v === '') return undefined;
  if (typeof v === 'number') return v;
  const s = String(v).replace(/&nbsp;|\u00a0/g, ' ').trim();
  if (/^\d+$/.test(s)) return Number(s);
  const m = s.match(/([\d.,]+)\s*([KMGT])?i?B?/i);
  if (!m) return undefined;
  // "1,234.5" uses comma for thousands; "1,4" uses it as the decimal mark
  let num = m[1];
  num = num.includes('.') || /,\d{3}(,|$)/.test(num) ? num.replace(/,/g, '') : num.replace(',', '.');
  const n = parseFloat(num);
  if (!isFinite(n)) return undefined;
  return Math.round(n * 1024 ** ({ K: 1, M: 2, G: 3, T: 4 }[(m[2] || '').toUpperCase()] || 0));
}

export const parseCount = (v) => {
  const n = parseInt(String(v ?? '').replace(/[^\d-]/g, ''), 10);
  return isFinite(n) ? n : undefined;
};

export function quality(name = '') {
  if (/\b(2160p|4k|uhd)\b/i.test(name)) return '4K';
  const m = name.match(/\b(1080|720|576|480)[pi]\b/i);
  return m ? `${m[1]}p` : undefined;
}

const text = (v) => (v == null ? undefined : String(v));
/** One shape for the native side, whichever kind of package produced it. */
export function normalize(s, provider) {
  if (!s) return null;
  const url = text(s.url);
  if (!url || !/^(https?:|magnet:)/i.test(url)) return null;
  const name = text(s.name) || url;
  let q = text(s.quality) || quality(name);
  if (!q && s.height) q = s.height >= 2000 ? '4K' : `${s.height}p`;
  return {
    provider, url, name, quality: q,
    kind: url.startsWith('magnet:') ? 'magnet' : s.resolved ? 'direct' : 'hoster',
    size: parseSize(s.sizeInBytes), seeders: parseCount(s.seeders), peers: parseCount(s.peers),
    host: text(s.host), headers: s.headers || undefined,
    subtitles: Array.isArray(s.subtitles) ? s.subtitles.filter((x) => x?.url).map((x) => ({ url: String(x.url), lang: text(x.lang) })) : undefined,
  };
}
