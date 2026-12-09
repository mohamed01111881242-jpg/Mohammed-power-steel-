const CACHE_NAME = "maaref-shell-v3";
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
  "./supervisor.webmanifest",
  "./supervisor-icon.svg",
  "./business-tools.html",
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
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  // HTML navigation stays network-first so account state and current screens do not go stale.
  if (request.mode === "navigate") {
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
    return;
  }

  // Cache only same-origin static assets. API, auth, RPC, and other dynamic fetches
  // have an empty destination and are deliberately never cached by this rule.
  const staticDestination = ["script", "style", "image", "font"].includes(request.destination);
  if (!staticDestination) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE_NAME);
    const cached = await cache.match(request);
    if (cached) return cached;
    try {
      const response = await fetch(request);
      if (response.ok && response.type === "basic") await cache.put(request, response.clone());
      return response;
    } catch (_) {
      return new Response("", {
        status: 504,
        statusText: "Offline asset unavailable",
        headers: { "Content-Type": "text/plain; charset=utf-8" }
      });
    }
  })());
});


self.addEventListener("push", (event) => {
  let data = { title: "معارف", body: "لديك تنبيه جديد", url: "./courier.html" };
  try { if (event.data) data = { ...data, ...event.data.json() }; }
  catch (_) { if (event.data) data.body = event.data.text(); }
  event.waitUntil(self.registration.showNotification(data.title || "معارف", {
    body: data.body || "لديك تنبيه جديد",
    tag: data.tag || "maaref-" + (data.notification_id || Date.now()),
    data: { url: data.url || "./courier.html" },
    dir: "rtl", lang: "ar", renotify: true
  }));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const target = new URL(event.notification.data?.url || "./courier.html", self.registration.scope).href;
  event.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((list) => {
    for (const client of list) {
      if (new URL(client.url).origin === self.location.origin) {
        client.navigate(target);
        return client.focus();
      }
    }
    return self.clients.openWindow(target);
  }));
});
