// Fixture site for tests/checks/audit-consent-probe.sh. One server answers for every host:
// the site itself (127.0.0.1), a tracker (tracker.localhost) and a third party no list knows
// (widget.localhost). Chromium resolves *.localhost to loopback, so nothing leaves the machine.
// Every request is appended to the log file as `host path`, which is how the check proves that a
// stopped request never arrived. Usage: server.mjs <log-file>; prints the port.
import http from 'node:http';
import { appendFileSync } from 'node:fs';

const log = process.argv[2];
let port = 0;
const T = () => `http://tracker.localhost:${port}`;
const W = () => `http://widget.localhost:${port}`;
const FB = 'https://connect.facebook.net/en_US/fbevents.js';
const waiting = `<script type="text/plain" data-category="marketing" src="${FB}"></script>`;
const notice = (buttons, attrs = 'id="site-cookie-notice"') =>
  `<div ${attrs} style="position:fixed;bottom:0;left:0;right:0;background:#fff;padding:20px">
  <p>We use cookies to measure visits.</p>${buttons.map((b) => `<button>${b}</button>`).join('')}</div>`;

const pages = {
  '/clean/': () => '<p>Nothing here.</p>',
  '/tracker/': () => `<script src="${FB}"></script>`,
  '/tag-manager/': () => '<script src="https://www.googletagmanager.com/gtm.js?id=GTM-TEST"></script>',
  '/waits/': () => waiting + notice(['Accept all', 'Reject all']),
  '/waits-es/': () => waiting + notice(['Aceptar', 'Rechazar', 'Ver preferencias']),
  '/accept-only/': () => waiting + notice(['Accept']),
  '/settings-only/': () => waiting + notice(['Accept', 'Cookie settings']),
  '/hidden-notice/': () => `${waiting}<script>window.Cookiebot = {};</script>`
    + notice(['Accept', 'Reject'], 'id="site-cookie-notice" hidden').replace('position:fixed', 'display:none'),
  '/shadow-notice/': () => `${waiting}<div id="host"></div><script>
    document.getElementById('host').attachShadow({ mode: 'open' }).innerHTML = ${JSON.stringify(notice(['Accept', 'Decline']))};</script>`,
  // A body class and a footer link are what a site with no notice also has.
  '/no-notice/': () => `<div class="cookie-links"><a href="/cookies/">Cookie settings</a></div>${waiting}`,
  '/essential/': () => `<script>document.cookie = 'wordpress_test_cookie=1; path=/';
    localStorage.setItem('wc_cart_hash_abc', 'x'); sessionStorage.setItem('wpEmojiSettingsSupports', '{}');</script>`,
  '/storage/': () => `<script>document.cookie = '_ga=SECRETVALUE1; path=/; max-age=63072000';
    localStorage.setItem('_hjSessionUser_1', 'SECRETVALUE2');</script>`,
  '/unknown-storage/': () => "<script>localStorage.setItem('theme-mode', 'dark');</script>",
  '/unknown-host/': () => `<script src="${W()}/w.js"></script>`,
  '/local-tracker/': () => `<script src="${T()}/t.js?uid=SECRETVALUE3"></script>
    <script>addEventListener('pagehide', () => navigator.sendBeacon('${T()}/beacon'));</script>`,
  // The first request is the site's own; only the redirect goes to the tracker.
  '/redirected/': () => '<img src="/go" alt="">',
  // A tracker known by its path only: no resolver rule covers its host.
  '/redirected-path/': () => '<img src="/go-path" alt="">',
  // Hidden, and it stores: a tracking frame looks like this.
  '/hidden-frame/': () => `<iframe src="${W()}/frame" style="display:none"></iframe>`,
  // The theme's own loader, with no marker an optimiser would leave.
  '/first-move/': () => `<script>addEventListener('mousemove', () => {
    const n = document.createElement('script'); n.src = '${T()}/late.js'; document.head.append(n); }, { once: true });</script>`,
  '/scroll-accepts/': () => `${waiting}${notice(['Accept', 'Reject'])}<div style="height:4000px"></div>
    <script>addEventListener('scroll', () => { document.cookie = '_fbp=SECRETVALUE7; path=/'; }, { once: true });</script>`,
  // An optimisation plugin that holds scripts until the first mouse move.
  '/delayed/': () => `<script type="rocketlazyloadscript" data-rocket-src="${FB}"></script>
    <script>addEventListener('mouseover', () => { for (const s of document.querySelectorAll('[data-rocket-src]')) {
      const n = document.createElement('script'); n.src = s.dataset.rocketSrc; s.replaceWith(n); } }, { once: true });</script>`,
};

const srv = http.createServer((req, res) => {
  const host = (req.headers.host || '').split(':')[0];
  const path = req.url.split('?')[0];
  appendFileSync(log, `${host} ${path}\n`);
  if (host === 'tracker.localhost') {
    res.writeHead(200, { 'content-type': 'text/javascript' });
    res.end("document.cookie = '_fbp=SECRETVALUE4; path=/';");
    return;
  }
  if (host === 'widget.localhost' && path === '/frame') {
    res.writeHead(200, { 'content-type': 'text/html' });
    res.end("<script>localStorage.setItem('amplitude_id_x', 'SECRETVALUE6');</script>");
    return;
  }
  if (host === 'widget.localhost') { res.writeHead(200, { 'content-type': 'text/javascript' }); res.end('1;'); return; }
  if (path === '/go') { res.writeHead(302, { location: `${T()}/pixel.gif` }); res.end(); return; }
  if (path === '/go-path') { res.writeHead(302, { location: `${W()}/matomo.php` }); res.end(); return; }
  if (path === '/moved/') { res.writeHead(302, { location: `${W()}/landing` }); res.end(); return; }
  if (path === '/forbidden/') { res.writeHead(403); res.end('no'); return; }
  if (!pages[path]) { res.writeHead(404); res.end(); return; }
  const headers = { 'content-type': 'text/html; charset=utf-8' };
  if (path === '/essential/') headers['set-cookie'] = 'PHPSESSID=SECRETVALUE5; path=/; HttpOnly';
  res.writeHead(200, headers);
  res.end(`<!doctype html><html lang="en"><head><title>${path}</title><link rel="icon" href="data:,"></head>
<body class="cookies-not-set"><h1>Fixture</h1>${pages[path]()}</body></html>`);
});
srv.listen(0, '127.0.0.1', () => { port = srv.address().port; console.log(port); });
