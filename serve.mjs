// The pages' server: the static front end, and /api forwarded to the Python
// process on loopback. One origin, so the Lab calls /api/... and the API
// itself never has to listen on the network.
//
//   /           the hub: the two doors, and The Relays (static)
//   /py/        the Python door, Pythia and pandapower (static; its clip is
//               served with byte ranges)
//   /jl/        the Julia door, Jurist and PowerModels.jl (static, the same)
//   /py/stepper/  the Stepper ("The Relays"): static, it never calls /api;
//                 /jl/stepper/ is the same app over PowerModels' recording;
//   /stepper/   moved: sent to /py/stepper/ (stepper/index.html does the
//               same on a plain static host);
//               its section #how says how the replay works
//   /lab/       the Lab: needs the API
//   /how/       moved: sent to /py/stepper/#how (how/index.html does the same
//               on a plain static host)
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
  '.mp4': 'video/mp4',
  '.md': 'text/markdown; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
};

// A directory's page is its index.html; a directory asked for without its
// trailing slash is sent to it, so the page's relative links resolve. The
// two app pages need their bundles; the two doors are plain HTML.
const PAGES = ['py/stepper', 'lab'];
const DIRECTORIES = [...PAGES, 'py', 'jl', 'jl/stepper'];
// Pages that moved, and where they went. A Location may carry a fragment.
const MOVED = {
  '/how': '/py/stepper/#how', '/how/': '/py/stepper/#how', '/how/index.html': '/py/stepper/#how',
  '/stepper': '/py/stepper/', '/stepper/': '/py/stepper/', '/stepper/index.html': '/py/stepper/',
};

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
  if (Object.hasOwn(MOVED, pathname)) return redirect(res, MOVED[pathname]);
  if (DIRECTORIES.some((page) => pathname === `/${page}`)) return redirect(res, `${pathname}/`);
  const file = path.normalize(path.join(ROOT, pathname.endsWith('/') ? `${pathname}index.html` : pathname));
  if (!file.startsWith(ROOT + path.sep)) {
    res.writeHead(403).end();
    return;
  }
  fs.stat(file, (err, stat) => {
    if (err || !stat.isFile()) {
      res.writeHead(404, { 'content-type': 'text/plain' }).end('not found');
      return;
    }
    const headers = {
      'content-type': TYPES[path.extname(file)] ?? 'application/octet-stream',
      'cache-control': 'no-cache',
      'accept-ranges': 'bytes',
    };
    // A video needs byte ranges: Safari will not play one without them, and
    // every browser seeks with them. One range only (bytes=a-b, a-, -n); a
    // range past the end is refused with 416, anything else gets the whole.
    const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range ?? '');
    if (range && (range[1] !== '' || range[2] !== '')) {
      const size = stat.size;
      let start = range[1] === '' ? size - Number(range[2]) : Number(range[1]);
      let end = range[1] === '' || range[2] === '' ? size - 1 : Math.min(Number(range[2]), size - 1);
      if (start < 0) start = 0;
      if (start >= size || start > end) {
        res.writeHead(416, { ...headers, 'content-range': `bytes */${size}` }).end();
        return;
      }
      res.writeHead(206, { ...headers, 'content-range': `bytes ${start}-${end}/${size}`, 'content-length': end - start + 1 });
      if (req.method === 'HEAD') { res.end(); return; }
      fs.createReadStream(file, { start, end }).on('error', () => res.destroy()).pipe(res);
      return;
    }
    res.writeHead(200, { ...headers, 'content-length': stat.size });
    if (req.method === 'HEAD') { res.end(); return; }
    fs.createReadStream(file).on('error', () => res.destroy()).pipe(res);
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
  console.log(`Grid Explorer on http://${WEB_HOST}:${WEB_PORT} (/, /py/, /jl/, /py/stepper/, /jl/stepper/, /lab/), API at 127.0.0.1:${API_PORT}`);
});

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    server.close(() => process.exit(0));
    server.closeAllConnections();
  });
}
