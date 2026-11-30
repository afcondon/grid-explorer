// The pages' server: the static front end, and /api forwarded to the Python
// process on loopback. One origin, so the Lab calls /api/... and the API
// itself never has to listen on the network.
//
//   /           redirects to /stepper/ until the overview page exists
//   /stepper/   the Stepper: static, it never calls /api
//   /lab/       the Lab: needs the API
//   /api/...    forwarded to the API
//
//   GE_WEB_PORT=3034 GE_API_PORT=3033 node serve.mjs
//
// Node's standard library only. Ports come from the environment so that a
// supervisor can place them; SIGTERM closes the listener and exits 0.

import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const need = (name) => {
  const raw = process.env[name];
  const n = Number.parseInt(raw ?? '', 10);
  if (!Number.isInteger(n)) {
    console.error(`${name} must be set to a port number (got ${JSON.stringify(raw)})`);
    process.exit(2);
  }
  return n;
};

const WEB_PORT = need('GE_WEB_PORT');
const API_PORT = need('GE_API_PORT');
const WEB_HOST = process.env.GE_WEB_HOST || '0.0.0.0';
const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'columns', 'web', 'public');

const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.woff2': 'font/woff2',
  '.md': 'text/markdown; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
};

// A directory's page is its index.html; a directory asked for without its
// trailing slash is sent to it, so the page's relative links resolve.
const PAGES = ['stepper', 'lab'];

function forward(req, res) {
  const upstream = http.request(
    { host: '127.0.0.1', port: API_PORT, method: req.method, path: req.url, headers: req.headers },
    (answer) => {
      res.writeHead(answer.statusCode ?? 502, answer.headers);
      answer.pipe(res);
    },
  );
  upstream.on('error', (err) => {
    res.writeHead(502, { 'content-type': 'application/json' });
    // The API's refusal shape (`Grid.Api.failureCodec`): no `data`, and no null.
    res.end(JSON.stringify({ success: false, error: `API unreachable on 127.0.0.1:${API_PORT}: ${err.code ?? err.message}` }));
  });
  req.pipe(upstream);
}

function redirect(res, location) {
  res.writeHead(302, { location, 'content-type': 'text/plain' }).end(`see ${location}`);
}

function serveStatic(req, res) {
  const pathname = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (PAGES.some((page) => pathname === `/${page}`)) return redirect(res, `${pathname}/`);
  const file = path.normalize(path.join(ROOT, pathname.endsWith('/') ? `${pathname}index.html` : pathname));
  if (!file.startsWith(ROOT + path.sep)) {
    res.writeHead(403).end();
    return;
  }
  fs.readFile(file, (err, body) => {
    if (err) {
      res.writeHead(404, { 'content-type': 'text/plain' }).end('not found');
      return;
    }
    res.writeHead(200, {
      'content-type': TYPES[path.extname(file)] ?? 'application/octet-stream',
      'cache-control': 'no-cache',
    });
    res.end(body);
  });
}

for (const page of PAGES) {
  if (!fs.existsSync(path.join(ROOT, page, 'bundle.js'))) {
    console.error(`${path.join(ROOT, page, 'bundle.js')} is missing: run \`make web\` first`);
    process.exit(2);
  }
}

// One bad request must not end the process. `decodeURIComponent` throws on a
// malformed escape (GET /%E0%A4%A did it), and this server faces the network.
const server = http.createServer((req, res) => {
  try {
    if (req.url === '/api' || req.url.startsWith('/api/')) forward(req, res);
    else serveStatic(req, res);
  } catch (err) {
    const malformed = err instanceof URIError;
    if (!malformed) console.error(err);
    if (!res.headersSent) res.writeHead(malformed ? 400 : 500, { 'content-type': 'text/plain' });
    res.end(malformed ? 'malformed URL' : 'server error');
  }
});
server.requestTimeout = 60_000;

server.listen(WEB_PORT, WEB_HOST, () => {
  console.log(`Grid Explorer on http://${WEB_HOST}:${WEB_PORT} (/stepper/, /lab/), API at 127.0.0.1:${API_PORT}`);
});

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    server.close(() => process.exit(0));
    server.closeAllConnections();
  });
}
