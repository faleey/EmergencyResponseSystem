// Service worker of the crews' check-in page: shows the notifications the board sends
// while the page is closed (EmergencyResponse.Push). It keeps no pages or data.

self.addEventListener("install", () => self.skipWaiting())
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()))

self.addEventListener("push", (event) => {
  let data = {}
  try {
    data = event.data ? event.data.json() : {}
  } catch (_) {
    // Shown without text below: a browser withdraws the permission of a page that
    // receives a message and shows nothing.
  }

  event.waitUntil(
    self.registration.showNotification(data.title || "Einsatzlage", {
      body: data.body || "",
      tag: data.tag,
      renotify: Boolean(data.tag),
      icon: "/images/app-192.png",
      badge: "/images/app-192.png",
      vibrate: [300, 150, 300],
      data: {url: data.url || "/"},
    })
  )
})

// A tap opens the check-in page, or shows it if it is still open somewhere.
self.addEventListener("notificationclick", (event) => {
  event.notification.close()
  const url = new URL(event.notification.data?.url || "/", self.location.origin)

  event.waitUntil(
    self.clients.matchAll({type: "window", includeUncontrolled: true}).then((windows) => {
      const open = windows.find((w) => new URL(w.url).pathname === url.pathname)
      return open ? open.focus() : self.clients.openWindow(url.href)
    })
  )
})
