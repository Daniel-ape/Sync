// JavaScriptCore has no timers or console. Everything goes through the native __host object.
const timers = new Map();
let nextTimer = 1;
globalThis.setTimeout = (fn, ms = 0, ...args) => {
  const id = nextTimer++;
  timers.set(id, () => { timers.delete(id); fn(...args); });
  __host.timer(id, Math.max(0, Number(ms) || 0));
  return id;
};
globalThis.setInterval = (fn, ms = 0, ...args) => {
  const id = nextTimer++;
  const wait = Math.max(10, Number(ms) || 0);
  timers.set(id, () => { fn(...args); if (timers.has(id)) __host.timer(id, wait); });
  __host.timer(id, wait);
  return id;
};
globalThis.clearTimeout = globalThis.clearInterval = (id) => { timers.delete(id); };
export const fireTimer = (id) => { const t = timers.get(id); if (t) t(); };

const show = (v) => {
  if (typeof v === 'string') return v;
  if (v instanceof Error) return `${v.name}: ${v.message}`;
  try { return JSON.stringify(v) ?? String(v); } catch { return String(v); }
};
const log = (level) => (...a) => __host.log(level, a.map(show).join(' ').slice(0, 2000));
globalThis.console = { log: log('info'), info: log('info'), debug: log('info'), warn: log('warn'), error: log('error'), trace: log('info') };
