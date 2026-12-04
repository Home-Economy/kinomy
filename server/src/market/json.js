// JSON with numbers kept as their exact source text, so prices and sizes
// never pass through a float (Node 22's JSON.parse reviver gets the source).
export function parseExact(text) {
  return JSON.parse(text, (_key, value, context) =>
    (typeof value === 'number' ? context?.source ?? String(value) : value));
}

export async function fetchJson(url, { headers = {}, timeoutMs = 10_000 } = {}) {
  const res = await fetch(url, { headers: { accept: 'application/json', ...headers }, signal: AbortSignal.timeout(timeoutMs) });
  const text = await res.text();
  if (!res.ok) throw new Error(`${res.status} ${url.split('?')[0]}: ${text.slice(0, 200)}`);
  return parseExact(text);
}
