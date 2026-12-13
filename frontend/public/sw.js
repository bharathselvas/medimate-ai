const SHELL_CACHE = "medimate-shell-v1";
const SHELL_ASSETS = ["/", "/manifest.webmanifest", "/logo.svg", "/icon-192.png", "/icon-512.png", "/apple-touch-icon.png", "/badge-72.png"];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(SHELL_CACHE).then((cache) => cache.addAll(SHELL_ASSETS).catch(() => undefined)).then(() => self.skipWaiting()),
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== SHELL_CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== "GET" || url.origin !== self.location.origin || url.pathname.startsWith("/api/") || url.pathname === "/health") {
    return;
  }
  if (event.request.mode === "navigate") {
    event.respondWith(fetch(event.request).catch(() => caches.match("/")));
  }
});

function broadcastUpdate(payload) {
  try {
    const channel = new BroadcastChannel("medimate-notifications");
    channel.postMessage(payload);
    channel.close();
  } catch {}
}

self.addEventListener("push", (event) => {
  let payload = {};
  try {
    payload = event.data ? event.data.json() : {};
  } catch {
    payload = { title: "MediMate AI", body: event.data ? event.data.text() : "Medication reminder" };
  }
  const title = payload.title || "MediMate AI";
  const options = {
    body: payload.body || "Time to check your medication schedule.",
    icon: payload.icon || "/icon-192.png",
    badge: payload.badge || "/badge-72.png",
    tag: payload.tag || "medimate-reminder",
    renotify: true,
    requireInteraction: payload.requireInteraction !== false,
    vibrate: [200, 100, 200],
    actions: Array.isArray(payload.actions) ? payload.actions : [],
    data: {
      url: payload.url || "/schedule",
      actionUrls: payload.actionUrls || {},
    },
  };
  event.waitUntil(
    self.registration.getNotifications({ tag: options.tag }).then((existing) => {
      if (existing.some((item) => item.title === title && options.tag && options.tag.startsWith("dose-"))) {
        return Promise.resolve();
      }
      return Promise.all([
        self.registration.showNotification(title, options),
        typeof payload.badgeCount === "number" && self.navigator && "setAppBadge" in self.navigator
          ? (payload.badgeCount > 0 ? self.navigator.setAppBadge(payload.badgeCount) : self.navigator.clearAppBadge()).catch(() => undefined)
          : Promise.resolve(),
      ]);
    }),
  );
});

async function openOrFocusApp(targetPath) {
  const targetUrl = new URL(targetPath || "/schedule", self.location.origin).href;
  const clientList = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
  for (const client of clientList) {
    if (new URL(client.url).origin === self.location.origin) {
      if ("navigate" in client && new URL(client.url).pathname !== new URL(targetUrl).pathname) {
        await client.navigate(targetUrl).catch(() => undefined);
      }
      return client.focus();
    }
  }
  return self.clients.openWindow(targetUrl);
}

self.addEventListener("notificationclick", (event) => {
  const notification = event.notification;
  const data = notification.data || {};
  notification.close();

  if (event.action && data.actionUrls && data.actionUrls[event.action]) {
    const actionUrl = data.actionUrls[event.action];
    event.waitUntil(
      fetch(actionUrl, { method: "POST" })
        .then(async (res) => {
          if (!res.ok) throw new Error("Action failed");
          const result = await res.json().catch(() => ({}));
          broadcastUpdate({ type: "dose-updated", result });
          if (typeof result.badge_count === "number" && self.navigator && "setAppBadge" in self.navigator) {
            await (result.badge_count > 0 ? self.navigator.setAppBadge(result.badge_count) : self.navigator.clearAppBadge()).catch(() => undefined);
          }
        })
        .catch(() => openOrFocusApp(data.url || "/schedule")),
    );
    return;
  }

  event.waitUntil(openOrFocusApp(data.url || "/schedule"));
});
