// Hanya menyimpan cangkang aplikasi; data Supabase selalu diambil langsung.
const C = 'cbt-v1';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', e => {
  const q = e.request;
  if (q.method !== 'GET' || new URL(q.url).origin !== location.origin) return;
  e.respondWith(fetch(q).then(r => {
    if (r.ok) { const c = r.clone(); caches.open(C).then(x => x.put(q, c)); }
    return r;
  }).catch(() => caches.match(q, { ignoreSearch: true })));
});
