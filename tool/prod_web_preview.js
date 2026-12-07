#!/usr/bin/env node
// Serves the production Flutter web build on https://localhost:9443 and
// reverse-proxies the site/API to https://enclavd.com. The point is SAME
// ORIGIN: the browser then sends the HttpOnly session cookie on every API
// call, which a page on the flutter dev server's port cannot do.
//
// Usage: node tool/prod_web_preview.js [--port 9443] [--host enclavd.com]
//
// Requires build/web. Build it with
//   flutter build web --release --no-tree-shake-icons
// because the dynamic FA7 icon maps are invisible to the web icon
// tree-shaker (the build otherwise ships a ~7 KB subset and most icons
// render blank).

const fs = require('fs');
const path = require('path');
const https = require('https');

const args = process.argv.slice(2);
const argValue = (name, fallback) => {
  const i = args.indexOf(name);
  return i >= 0 && args[i + 1] ? args[i + 1] : fallback;
};

const PORT = Number(argValue('--port', '8443'));
const UPSTREAM = argValue('--host', 'enclavd.com');
const ROOT = path.resolve(__dirname, '..', 'build', 'web');
const CERT = path.resolve(__dirname, 'dev-certs', 'localhost.pem');
const KEY = path.resolve(__dirname, 'dev-certs', 'localhost-key.pem');

if (!fs.existsSync(path.join(ROOT, 'index.html'))) {
  console.error(`No web build at ${ROOT}. Run: flutter build web --release`);
  process.exit(1);
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.wasm': 'application/wasm',
  '.bin': 'application/octet-stream',
  '.map': 'application/json; charset=utf-8',
};

function serveStatic(req, res, pathname) {
  const clean = decodeURIComponent(pathname.split('?')[0]);
  const candidate = path.resolve(ROOT, '.' + clean);
  // Never escape the build directory.
  if (!candidate.startsWith(ROOT + path.sep) && candidate !== ROOT) return false;
  if (!fs.existsSync(candidate) || !fs.statSync(candidate).isFile()) return false;
  const ext = path.extname(candidate).toLowerCase();
  res.writeHead(200, {
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Cache-Control': ext === '.html' ? 'no-store' : 'public, max-age=3600',
  });
  fs.createReadStream(candidate).pipe(res);
  return true;
}

function proxy(req, res, pathname, isApi) {
  const headers = { ...req.headers, host: UPSTREAM };
  // The upstream CSRF/origin checks expect enclavd.com, not localhost.
  headers.origin = `https://${UPSTREAM}`;
  if (headers.referer) headers.referer = `https://${UPSTREAM}${pathname}`;
  const upstream = https.request(
    {
      host: UPSTREAM,
      port: 443,
      method: req.method,
      path: pathname,
      headers,
      rejectUnauthorized: false,
    },
    (up) => {
      const out = { ...up.headers };
      // Absolute redirects to enclavd.com must stay on this origin, or the
      // browser leaves the proxy (and the app loses its same-origin cookie).
      if (out.location) {
        out.location = out.location.replace(
          new RegExp(`^https?://${UPSTREAM.replace(/\./g, '\\.')}`),
          '',
        );
      }
      // Keep the browser on https://localhost.
      if (Array.isArray(out['set-cookie'])) {
        out['set-cookie'] = out['set-cookie'].map((c) =>
          c.replace(/;\s*Domain=[^;]+/i, ''),
        );
      }
      console.log(`${req.method} ${pathname} -> ${up.statusCode}`);
      res.writeHead(up.statusCode || 502, out);
      up.pipe(res);
    },
  );
  upstream.on('error', (err) => {
    console.error('proxy error', req.method, pathname, err.message);
    if (!res.headersSent) {
      res.writeHead(502, { 'Content-Type': 'text/plain' });
    }
    res.end('Upstream unavailable');
  });
  req.pipe(upstream);
}

const server = https.createServer(
  {
    key: fs.readFileSync(KEY),
    cert: fs.readFileSync(CERT),
  },
  (req, res) => {
    const url = new URL(req.url, `https://localhost:${PORT}`);
    const pathname = url.pathname;
    // Keep the query string on proxied requests: /api/v1/auth?action=rate_state
    // is what feeds the login countdown/captcha UI.
    const pathWithQuery = pathname + url.search;

    // API + auth always go to production.
    const isApi =
      pathname.startsWith('/api/') ||
      pathname === '/api' ||
      pathname === '/login' ||
      pathname === '/auth' ||
      pathname === '/logout' ||
      pathname === '/register' ||
      pathname === '/process_register' ||
      pathname === '/reset-password' ||
      pathname === '/changelog' ||
      pathname.startsWith('/uploads/');

    if (isApi) {
      console.log(`${req.method} ${pathWithQuery} (api)`);
      return proxy(req, res, pathWithQuery, true);
    }

    // Flutter web assets win when present; anything else (avatars, images
    // served by the site) falls through to production.
    if (serveStatic(req, res, pathname)) return;
    if (pathname !== '/' && !pathname.endsWith('.html')) {
      return proxy(req, res, pathname, false);
    }

    // SPA route: hand back index.html so a refresh on /feed still boots.
    res.writeHead(200, {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
    });
    fs.createReadStream(path.join(ROOT, 'index.html')).pipe(res);
  },
);

server.listen(PORT, '127.0.0.1', () => {
  console.log(`Enclavd prod web preview: https://localhost:${PORT}/`);
  console.log(`API proxied to https://${UPSTREAM}`);
  console.log('Use Chrome with --ignore-certificate-errors for the self-signed cert.');
});
