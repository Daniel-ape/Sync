import axios from 'axios';
import settle from 'axios/lib/core/settle';
import buildURL from 'axios/lib/helpers/buildURL';
import buildFullPath from 'axios/lib/core/buildFullPath';

const pending = new Map();
let nextId = 1;

export function finishHttp(id, json) {
  const done = pending.get(id);
  if (!done) return;
  pending.delete(id);
  done(JSON.parse(json));
}

function toBytes(b64) {
  const s = atob(b64), out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out.buffer;
}

function adapter(config) {
  return new Promise((resolve, reject) => {
    const fail = (msg, code) => reject(new axios.AxiosError(msg, code, config, null));
    const headers = {};
    for (const [k, v] of Object.entries(config.headers || {})) if (v != null && v !== false) headers[k] = String(v);
    if (config.auth) headers.Authorization = 'Basic ' + btoa(`${config.auth.username || ''}:${config.auth.password || ''}`);
    let body = config.data;
    if (body != null && typeof body !== 'string') body = String(body);
    const binary = config.responseType === 'arraybuffer';
    const id = nextId++;
    if (config.cancelToken) config.cancelToken.promise.then((c) => { if (pending.delete(id)) reject(c); });
    if (config.signal) {
      if (config.signal.aborted) return reject(new axios.CanceledError());
      config.signal.addEventListener?.('abort', () => { if (pending.delete(id)) reject(new axios.CanceledError()); });
    }
    pending.set(id, (r) => {
      if (r.error) return fail(r.error, r.timeout ? 'ECONNABORTED' : 'ERR_NETWORK');
      const h = {};
      for (const [k, v] of Object.entries(r.headers || {})) {
        const key = k.toLowerCase();
        h[key] = key === 'set-cookie' && !Array.isArray(v) ? [v] : v;
      }
      settle(resolve, reject, { data: binary ? toBytes(r.base64 || '') : r.body || '', status: r.status, statusText: '', headers: h, config, request: { responseURL: r.url } });
    });
    __host.http(id, JSON.stringify({
      url: buildURL(buildFullPath(config.baseURL, config.url), config.params, config.paramsSerializer),
      method: (config.method || 'get').toUpperCase(), headers, body: body ?? null,
      timeout: config.timeout || 20000, binary, followRedirects: config.maxRedirects !== 0,
    }));
  });
}

export const createHttp = () => axios.create({ adapter });
