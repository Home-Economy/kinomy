// Lightweight async gzip/brotli response compression for /api JSON responses.
// Keeps payloads ~70-85% smaller over mobile networks with zero external deps.
import { promisify } from 'node:util';
import zlib from 'node:zlib';

const gzip = promisify(zlib.gzip);
const brotli = promisify(zlib.brotliCompress);
const MIN_BYTES = 1024;
const COMPRESSIBLE = /^(application\/json|text\/|application\/javascript|image\/svg\+xml)/i;

export function pickEncoding(header) {
  if (!header || typeof header !== 'string') return null;
  if (/\bbr\b/i.test(header)) return 'br';
  if (/\bgzip\b/i.test(header)) return 'gzip';
  return null;
}

export function compressBuffer(buf, encoding, { staticAsset = false } = {}) {
  return encoding === 'br'
    ? brotli(buf, { params: { [zlib.constants.BROTLI_PARAM_QUALITY]: staticAsset ? 6 : 4 } })
    : gzip(buf, { level: staticAsset ? 7 : 6 });
}

export function compressMiddleware() {
  return (req, res, next) => {
    const encoding = pickEncoding(req.headers['accept-encoding']);
    if (!encoding || req.method === 'HEAD') return next();

    const origSend = res.send.bind(res);
    res.send = function compressedSend(body) {
      if (res.headersSent || res.getHeader('Content-Encoding')) return origSend(body);
      const buf = Buffer.isBuffer(body)
        ? body
        : typeof body === 'string'
          ? Buffer.from(body, 'utf8')
          : null;
      const contentType = String(res.getHeader('Content-Type') || '');
      if (!buf || buf.length < MIN_BYTES || !COMPRESSIBLE.test(contentType)) {
        return origSend(body);
      }

      const work = compressBuffer(buf, encoding);

      work.then((compressed) => {
        if (res.headersSent) return;
        res.vary('Accept-Encoding');
        if (compressed.length >= buf.length) return origSend(buf);
        res.setHeader('Content-Encoding', encoding);
        res.setHeader('Content-Length', compressed.length);
        res.removeHeader('ETag');
        origSend(compressed);
      }).catch(() => {
        if (!res.headersSent) origSend(buf);
      });
      return res;
    };

    next();
  };
}
