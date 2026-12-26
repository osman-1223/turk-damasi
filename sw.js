// Önce internetten dener (hep güncel sürüm), internet yoksa önbellekten açar: oyun çevrimdışı çalışır.
const C = 'dama-v1';
self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(C).then((c) => c.addAll(['./', './index.html', './manifest.json', './icon-192.png', './icon-512.png'])).then(() => self.skipWaiting()));
});
self.addEventListener('activate', (e) => {
  e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== C).map((k) => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', (e) => {
  const r = e.request;
  if (r.method !== 'GET') return;
  const u = new URL(r.url);
  if (u.hostname.endsWith('supabase.co')) return;          // sunucu çağrıları asla önbelleğe alınmaz
  e.respondWith(
    fetch(r).then((res) => {
      if (res.ok && (u.origin === location.origin || u.hostname === 'cdn.jsdelivr.net')) {
        const cp = res.clone(); caches.open(C).then((c) => c.put(r, cp));
      }
      return res;
    }).catch(() => caches.match(r).then((m) => m || caches.match('./index.html')))
  );
});
