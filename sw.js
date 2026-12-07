const CACHE_NAME = "maaref-shell-v2";
const SHELL = [
  "./",
  "./index.html",
  "./app.html",
  "./customer.html",
  "./provider.html",
  "./courier.html",
  "./bus.html",
  "./admin.html",
  "./bus-admin.html",
  "./city-admin.html",
  "./supervisor.html",
  "./business-tools.html",
  "./bus-admin.html",
  "./city-admin.html",
  "./supervisor.html",
  "./obour.html",
  "./offline.html",
  "./maaref.webmanifest",
  "./icons/maaref-icon.svg",
  "./icons/maaref-maskable.svg"
];

self.addEventListener("install", (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE_NAME);
    await Promise.all(SHELL.map(async (url) => {
      try {
        const response = await fetch(url, { cache: "reload" });
        if (response.ok && response.type === "basic") await cache.put(url, response);
      } catch (_) {
        // Optional shell resources must not block installation.
      }
    }));
    await self.skipWaiting();
  })());
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys
      .filter((key) => key.startsWith("maaref-shell-") && key !== CACHE_NAME)
      .map((key) => caches.delete(key)));
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET" || request.mode !== "navigate") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  event.respondWith((async () => {
    try {
      const response = await fetch(request);
      if (response.ok && response.type === "basic") {
        const cache = await caches.open(CACHE_NAME);
        await cache.put(request, response.clone());
      }
      return response;
    } catch (_) {
      const cache = await caches.open(CACHE_NAME);
      const cached = await cache.match(request, { ignoreSearch: true });
      if (cached) return cached;
      const fallback = await cache.match("./offline.html");
      return fallback || new Response("أنت غير متصل حاليًا. أعد الاتصال بالإنترنت وحاول مرة أخرى.", {
        status: 503,
        headers: { "Content-Type": "text/plain; charset=utf-8" }
      });
    }
  })());
});
