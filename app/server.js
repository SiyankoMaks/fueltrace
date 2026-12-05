import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { connectLocal, readMetadata } from '../script/local-chain.js';
import { verifyPdf } from '../script/passports.js';
import { findPassport, readSnapshot } from './registry.js';

const staticFiles = new Map([
  ['/', ['index.html', 'text/html; charset=utf-8']],
  ['/app.js', ['app.js', 'text/javascript; charset=utf-8']],
  ['/styles.css', ['styles.css', 'text/css; charset=utf-8']],
]);
const host = '127.0.0.1';
const port = Number(process.env.FUELTRACE_APP_PORT ?? '4173');

function json(response, code, body) {
  response.writeHead(code, { 'Content-Type': 'application/json; charset=utf-8' });
  response.end(JSON.stringify(body));
}

async function servePassport(response, chain, data, batchId, variant) {
  const passport = await findPassport(chain, data, batchId);
  if (passport.status) return json(response, 404, { status: passport.status });
  let path = passport.metadata.pdfPath;
  if (variant !== 'original') {
    if (batchId !== data.passportCheck.batchId) return json(response, 404, { status: 'MissingFile' });
    path = variant === 'altered' ? data.passportCheck.alteredPdfPath : data.passportCheck.missingPdfPath;
  }
  const { status, sha256, bytes } = await verifyPdf(path, passport.sha256);
  if (status !== 'Verified') {
    const code = { HashMismatch: 409, MissingFile: 404, ReadError: 500 }[status];
    return json(response, code, { status, sha256, expected: passport.sha256 });
  }
  response.writeHead(200, {
    'Content-Type': 'application/pdf',
    'Content-Length': bytes.length,
    'Content-Disposition': `inline; filename="${passport.metadata.passportId}.pdf"`,
    'X-Passport-Sha256': sha256,
  });
  response.end(bytes);
}

async function start() {
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('FUELTRACE_APP_PORT должен быть номером порта от 1 до 65535.');
  const data = await readMetadata();
  const chain = await connectLocal();
  const server = createServer(async (request, response) => {
    response.setHeader('Cache-Control', 'no-store');
    response.setHeader('X-Content-Type-Options', 'nosniff');
    response.setHeader('Content-Security-Policy', "default-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'");
    if (request.method !== 'GET') return json(response, 405, { status: 'MethodNotAllowed' });
    const path = request.url;
    try {
      if (staticFiles.has(path)) {
        const [file, type] = staticFiles.get(path);
        const body = await readFile(new URL(`public/${file}`, import.meta.url));
        response.writeHead(200, { 'Content-Type': type });
        response.end(body);
      } else if (path === '/api/stations') {
        json(response, 200, await readSnapshot(chain, data));
      } else {
        const passport = /^\/api\/passports\/([A-Z0-9][A-Z0-9-]{0,30})\/(original|altered|missing)$/.exec(path);
        if (passport) await servePassport(response, chain, data, passport[1], passport[2]);
        else json(response, 404, { status: 'NotFound' });
      }
    } catch (error) {
      console.error(error.shortMessage ?? error.message);
      json(response, 503, { status: 'ChainUnavailable' });
    }
  });
  server.once('error', error => {
    console.error(error.message);
    chain.provider.destroy();
    process.exitCode = 1;
  });
  server.listen(port, host, () => console.log(`FuelTrace http://${host}:${port}`));
}

try {
  await start();
} catch (error) {
  console.error(error.shortMessage ?? error.message);
  process.exitCode = 1;
}
