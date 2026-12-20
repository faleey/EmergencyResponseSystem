// LiveView hooks for the operations board.
import * as L from "../vendor/leaflet"

const escapeHtml = (value) =>
  String(value ?? "").replace(/[&<>"']/g, (c) => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"})[c])

const round = (n, digits = 6) => Math.round(n * 10 ** digits) / 10 ** digits

const debounce = (fn, ms) => {
  let t
  return (...args) => {
    clearTimeout(t)
    t = setTimeout(() => fn(...args), ms)
  }
}

// A layer of map tiles. Where the laptop keeps tiles for the time without internet
// (source.offline), it is asked first, and the map service only for a tile it does not
// have.
const tileLayer = (source, options) => {
  if (!source.offline) return L.tileLayer(source.url, options)
  const layer = L.tileLayer(source.offline, options)
  layer.on("tileerror", ({tile, coords}) => {
    if (tile.dataset.upstream) return
    tile.dataset.upstream = "1"
    tile.src = L.Util.template(source.url, {s: "a", r: "", z: coords.z, x: coords.x, y: coords.y})
  })
  return layer
}

// Adds base layer + optional overlay described by EmergencyResponseWeb.MapConfig.
const addLayers = (map, config) => {
  const layers = []
  const {attribution, maxNativeZoom, maxZoom} = config.base
  layers.push(tileLayer(config.base, {attribution, maxNativeZoom, maxZoom}).addTo(map))
  if (config.overlay && config.overlay.url) {
    layers.push(
      tileLayer(config.overlay, {opacity: config.overlay.opacity ?? 0.6, maxZoom: 20}).addTo(map),
    )
  }
  map.setMaxZoom(maxZoom || 20)
  return layers
}

// Keeps Leaflet sized correctly when panels/tabs/modals change size.
const watchSize = (hook) => {
  hook.resizeObserver = new ResizeObserver(() => hook.map && hook.map.invalidateSize())
  hook.resizeObserver.observe(hook.el)
}

// What kind of incident, in a ring coloured by priority, with its number.
const pinHtml = (m) =>
  `<div class="ers-pin${m.done ? " ers-pin-done" : ""}" style="--pin:${escapeHtml(m.color)}"><span>${escapeHtml(m.icon)}</span></div>` +
  `<b class="ers-pin-number">${escapeHtml(m.number)}</b>`

const incidentIcon = (m) =>
  L.divIcon({
    className: "ers-marker",
    html: pinHtml(m),
    iconSize: [36, 36],
    iconAnchor: [18, 40],
    popupAnchor: [0, -38],
  })

// Several incidents too close to each other for a pin each, in the most urgent one's colour.
const groupHtml = (group) =>
  `<div class="ers-group" style="--pin:${escapeHtml(group[0].color)}">${group.length}</div>`

const groupIcon = (group) =>
  L.divIcon({className: "ers-marker", html: groupHtml(group), iconSize: [42, 42], iconAnchor: [21, 21], popupAnchor: [0, -20]})

// Incidents come most urgent first. Each one joins the first group within `distance`
// pixels, so a group stands where its most urgent incident is, and groups never overlap.
const groupIncidents = (map, incidents, distance, zoom = map.getZoom()) => {
  const groups = []
  for (const m of incidents) {
    const at = map.project([m.lat, m.lon], zoom)
    const near = groups.find((g) => g.done === !!m.done && g.at.distanceTo(at) < distance)
    if (near) near.incidents.push(m)
    else groups.push({at, done: !!m.done, incidents: [m]})
  }
  return groups.map((g) => g.incidents)
}

const GROUP_DISTANCE = 44
// From here on zooming in further does not help to tell neighbours apart.
const CLOSEST_ZOOM = 18

const stationIcon = (s) =>
  L.divIcon({
    className: "ers-marker",
    html: `<div class="ers-station">${escapeHtml(s.short || s.name.slice(0, 2))}</div>`,
    iconSize: [34, 26],
    iconAnchor: [17, 13],
  })

const popupHtml = (m, labels) => `
  <div class="ers-popup">
    <div class="ers-popup-head"><strong>#${escapeHtml(m.number)}</strong> ${escapeHtml(m.type)}</div>
    <div class="ers-popup-title">${escapeHtml(m.title)}</div>
    ${m.address ? `<div class="ers-popup-line">${escapeHtml(m.address)}</div>` : ""}
    <div class="ers-popup-line"><em>${escapeHtml(m.status)}</em></div>
    ${m.teams.length ? `<div class="ers-popup-line">${escapeHtml(labels.teams)}: ${m.teams.map(escapeHtml).join(", ")}</div>` : ""}
    <button type="button" class="ers-popup-btn" data-open-incident="${escapeHtml(m.id)}">${escapeHtml(labels.open)}</button>
  </div>`

const groupPopupHtml = (group, labels) => `
  <div class="ers-popup">
    <div class="ers-popup-head">${group.length} ${escapeHtml(labels.incidents)}</div>
    ${group
      .map(
        (m) => `<button type="button" class="ers-popup-row" style="--pin:${escapeHtml(m.color)}" data-open-incident="${escapeHtml(m.id)}">
          <strong>#${escapeHtml(m.number)}</strong> ${escapeHtml(m.icon)} ${escapeHtml(m.title)}</button>`,
      )
      .join("")}
  </div>`

// Shows all open incidents and follows new ones, until somebody moves the map.
export const OpsMap = {
  mounted() {
    this.incidents = []
    this.shown = new Map()
    this.layers = []
    this.layerKey = null
    this.labels = {}
    this.following = true
    this.map = L.map(this.el, {zoomSnap: 0.5})

    // The map has no size while its tab is hidden on a phone.
    this.resizeObserver = new ResizeObserver(() => {
      this.map.invalidateSize()
      this.follow()
    })
    this.resizeObserver.observe(this.el)

    this.map.on("movestart zoomstart", () => {
      if (!this.fitting) this.setFollowing(false)
    })
    this.map.on("zoomend", () => this.drawIncidents())
    this.map.on(
      "moveend",
      debounce(() => {
        const c = this.map.getCenter()
        this.pushEvent("map_moved", {lat: round(c.lat), lon: round(c.lng), zoom: Math.round(this.map.getZoom())})
      }, 500),
    )

    this.el.addEventListener("click", (e) => {
      const button = e.target.closest("[data-open-incident]")
      if (button) this.pushEvent("open_incident", {id: button.dataset.openIncident})
    })

    // Leaflet only does this while the map itself has the focus, not a button in the popup.
    this.el.addEventListener("keydown", (e) => {
      if (e.key === "Escape") this.map.closePopup()
    })

    this.handleEvent("map:data", (data) => this.update(data))
    this.handleEvent("map:focus", ({id}) => setTimeout(() => this.focus(id), 80))
    this.pushEvent("map_ready", {}, (data) => this.update(data))
  },

  update({config, markers, stations, labels}) {
    this.labels = labels
    this.incidents = markers
    this.applyConfig(config)
    this.addShowAll()
    this.updateStations(stations || [])
    this.drawIncidents()

    const placesKey = JSON.stringify(markers.map((m) => [m.lat, m.lon, m.done]))
    if (placesKey !== this.placesKey) {
      this.placesKey = placesKey
      this.follow()
    }
  },

  // Only what has changed is replaced, so that an open popup stays open.
  drawIncidents() {
    const groups = groupIncidents(this.map, this.incidents, GROUP_DISTANCE)
    const seen = new Set()
    groups.forEach((group, i) => {
      const id = group.map((m) => m.id).join("-")
      const key = JSON.stringify(group)
      seen.add(id)
      let shown = this.shown.get(id)
      if (!shown) {
        shown = {group, marker: L.marker([group[0].lat, group[0].lon], {icon: groupIcon(group)}).addTo(this.map)}
        shown.marker.on("click", () => this.separate(shown.group))
        this.openWithKeyboard(shown)
        this.shown.set(id, shown)
      }
      const {marker} = shown
      marker.setZIndexOffset((groups.length - i) * 1000)
      if (shown.key === key) return
      shown.key = key
      shown.group = group
      marker.setLatLng([group[0].lat, group[0].lon])
      if (group.length === 1) {
        marker.setIcon(incidentIcon(group[0]))
        this.setPopup(marker, popupHtml(group[0], this.labels))
      } else {
        marker.setIcon(groupIcon(group))
        if (!this.separable(group)) this.setPopup(marker, groupPopupHtml(group, this.labels))
      }
      // Said by a screen reader in place of the symbols in the pin.
      marker
        .getElement()
        ?.setAttribute("aria-label", group.length === 1 ? `#${group[0].number} ${group[0].title}` : `${group.length} ${this.labels.incidents}`)
    })

    for (const [id, {marker}] of this.shown) {
      if (!seen.has(id)) {
        marker.remove()
        this.shown.delete(id)
      }
    }
  },

  // Leaflet opens a pin's popup with Enter, but leaves the focus on the pin, and does
  // nothing for a group that has to be zoomed in on.
  openWithKeyboard(shown) {
    const {marker} = shown
    marker.on("keypress", ({originalEvent}) => {
      if (originalEvent.key !== "Enter") return
      const popup = marker.getPopup()
      if (popup) {
        this.popupFrom = marker
        // After Leaflet's own handler, which opens it.
        setTimeout(() => popup.getElement()?.querySelector("button")?.focus(), 0)
      } else {
        this.separate(shown.group)
        this.el.focus({preventScroll: true})
      }
    })
    marker.on("popupclose", () => {
      if (this.popupFrom !== marker) return
      this.popupFrom = null
      marker.getElement()?.focus({preventScroll: true})
    })
  },

  setPopup(marker, html) {
    if (marker.getPopup()) marker.setPopupContent(html)
    else marker.bindPopup(html, {maxHeight: 260})
  },

  separable(group) {
    return groupIncidents(this.map, group, GROUP_DISTANCE, CLOSEST_ZOOM).length > 1
  },

  // Zooms in on a group until it falls apart.
  separate(group) {
    if (group.length === 1 || !this.separable(group)) return
    this.setFollowing(false)
    const bounds = L.latLngBounds(group.map((m) => [m.lat, m.lon]))
    let zoom = Math.min(this.map.getBoundsZoom(bounds.pad(0.2)), CLOSEST_ZOOM)
    while (zoom < CLOSEST_ZOOM && groupIncidents(this.map, group, GROUP_DISTANCE, zoom).length === 1) zoom += 0.5
    this.map.setView(bounds.getCenter(), zoom)
  },

  setFollowing(following) {
    this.following = following
    this.showAll?.classList.toggle("ers-show-all-on", following)
  },

  follow() {
    const {x, y} = this.map.getSize()
    if (!this.following || !this.viewSet || !x || !y) return
    const open = this.incidents.filter((m) => !m.done)
    const places = open.length ? open : this.incidents
    if (!places.length) return
    this.fitting = true
    // Room for the pins, which stand above their place
    this.map.fitBounds(L.latLngBounds(places.map((m) => [m.lat, m.lon])), {
      paddingTopLeft: [30, 50],
      paddingBottomRight: [30, 25],
      maxZoom: 16,
      animate: false,
    })
    this.fitting = false
  },

  addShowAll() {
    if (this.showAll) return
    const control = L.control({position: "topleft"})
    control.onAdd = () => {
      const bar = L.DomUtil.create("div", "leaflet-bar")
      const button = L.DomUtil.create("button", "ers-show-all", bar)
      button.type = "button"
      button.id = "map-show-all"
      button.title = this.labels.show_all
      button.setAttribute("aria-label", this.labels.show_all)
      button.innerHTML = `<span class="hero-arrows-pointing-out size-4"></span>`
      L.DomEvent.disableClickPropagation(bar)
      button.addEventListener("click", () => {
        this.map.closePopup()
        this.setFollowing(true)
        this.follow()
      })
      this.showAll = button
      return bar
    }
    control.addTo(this.map)
    this.setFollowing(this.following)
  },

  updateStations(stations) {
    const key = JSON.stringify(stations)
    if (key === this.stationKey) return
    this.stationKey = key
    this.stationLayer?.remove()
    this.stationLayer = L.layerGroup(
      stations.map((s) =>
        L.marker([s.lat, s.lon], {icon: stationIcon(s), zIndexOffset: -500, keyboard: false}).bindTooltip(
          `${escapeHtml(this.labels.station || "")} ${escapeHtml(s.name)}`,
        ),
      ),
    ).addTo(this.map)
  },

  applyConfig(config) {
    const key = JSON.stringify([config.base, config.overlay])
    if (!this.viewSet) {
      this.fitting = true
      this.map.setView(config.center, config.zoom)
      this.fitting = false
      this.viewSet = true
    }
    if (key === this.layerKey) return
    this.layerKey = key
    this.layers.forEach((layer) => layer.remove())
    this.layers = addLayers(this.map, config)
  },

  focus(id) {
    const m = this.incidents.find((m) => m.id === id)
    if (!m) return
    const shown = () => [...this.shown.values()].find(({group}) => group.some((g) => g.id === id))
    this.setFollowing(false)
    this.map.invalidateSize()
    this.map.setView([m.lat, m.lon], Math.max(this.map.getZoom(), 16), {animate: false})
    if (shown().group.length > 1) this.map.setView([m.lat, m.lon], CLOSEST_ZOOM, {animate: false})
    shown().marker.openPopup()
  },

  destroyed() {
    this.resizeObserver?.disconnect()
    this.map?.remove()
  },
}

const pickerIcon = L.divIcon({
  className: "ers-marker",
  html: `<div class="ers-pin ers-pin-pick" style="--pin:#dc2626"><span></span></div>`,
  iconSize: [32, 32],
  iconAnchor: [16, 16],
})

export const LocationPicker = {
  mounted() {
    const config = JSON.parse(this.el.dataset.config)
    this.latInput = document.getElementById(this.el.dataset.latInput)
    this.lonInput = document.getElementById(this.el.dataset.lonInput)
    this.map = L.map(this.el, {zoomSnap: 0.5})
    addLayers(this.map, config)
    watchSize(this)

    const lat = parseFloat(this.el.dataset.lat)
    const lon = parseFloat(this.el.dataset.lon)
    if (Number.isFinite(lat) && Number.isFinite(lon)) {
      this.map.setView([lat, lon], 17)
      this.place(lat, lon)
    } else {
      this.map.setView(config.center, config.zoom)
    }

    this.map.on("click", (e) => {
      this.place(e.latlng.lat, e.latlng.lng)
      this.write(e.latlng.lat, e.latlng.lng)
    })
    // Leaflet moves a focused map with the arrow keys.
    this.el.addEventListener("keydown", (e) => {
      if (e.key !== "Enter" || e.target !== this.el) return
      e.preventDefault()
      const {lat, lng} = this.map.getCenter()
      this.place(lat, lng)
      this.write(lat, lng)
    })
    this.handleEvent("picker:set", ({lat, lon}) => {
      this.place(lat, lon)
      this.map.setView([lat, lon], Math.max(this.map.getZoom(), 17))
    })
    this.handleEvent("picker:clear", () => {
      this.marker?.remove()
      this.marker = null
    })
  },

  place(lat, lon) {
    if (!this.marker) {
      this.marker = L.marker([lat, lon], {icon: pickerIcon, draggable: true}).addTo(this.map)
      this.marker.on("dragend", () => {
        const p = this.marker.getLatLng()
        this.write(p.lat, p.lng)
      })
    } else {
      this.marker.setLatLng([lat, lon])
    }
  },

  // Writes the coordinates into the hidden form inputs and lets
  // LiveView's phx-change pick them up.
  write(lat, lon) {
    this.latInput.value = round(lat)
    this.lonInput.value = round(lon)
    this.latInput.dispatchEvent(new Event("input", {bubbles: true}))
  },

  destroyed() {
    this.resizeObserver?.disconnect()
    this.map?.remove()
  },
}

// Small map on a crew's phone with the incident they are assigned to. The
// element id contains the position, so a new job or place mounts a new map.
export const JobMap = {
  mounted() {
    const {config, lat, lon, color, number, icon} = this.el.dataset
    const at = [parseFloat(lat), parseFloat(lon)]
    this.map = L.map(this.el, {zoomSnap: 0.5}).setView(at, 16)
    addLayers(this.map, JSON.parse(config))
    L.marker(at, {icon: incidentIcon({number, color, icon, done: false}), interactive: false}).addTo(this.map)
    watchSize(this)
  },
  destroyed() {
    this.resizeObserver?.disconnect()
    this.map?.remove()
  },
}

// Map on the big screen: incidents with the units assigned to them, and
// firehouses with their available units. Zooms so that everything is visible.
const MAX_UNITS = 4
const unitChips = (units) =>
  units
    .slice(0, MAX_UNITS)
    .map((u) => `<span class="tv-unit" style="--unit:${escapeHtml(u.color)}">${escapeHtml(u.name)}</span>`)
    .join("") + (units.length > MAX_UNITS ? `<span class="tv-unit">+${units.length - MAX_UNITS}</span>` : "")

const screenIcon = (head, units) =>
  L.divIcon({
    className: "ers-marker",
    html: `<div class="tv-marker">${head}<div class="tv-units">${unitChips(units)}</div></div>`,
    iconSize: [0, 0],
  })

export const ScreenMap = {
  mounted() {
    this.map = L.map(this.el, {zoomSnap: 0.25, zoomControl: false})
    this.markers = L.layerGroup().addTo(this.map)
    this.map.on("zoomend", () => this.draw())
    this.resizeObserver = new ResizeObserver(() => {
      this.map.invalidateSize()
      this.fit()
    })
    this.resizeObserver.observe(this.el)
    this.handleEvent("screen:map", (data) => this.update(data))
    this.pushEvent("map_ready", {}, (data) => this.update(data))
  },

  update({config, incidents, stations}) {
    this.config = config
    const layerKey = JSON.stringify([config.base, config.overlay])
    if (layerKey !== this.layerKey) {
      this.layerKey = layerKey
      this.layers?.forEach((layer) => layer.remove())
      this.map.setView(config.center, config.zoom)
      this.layers = addLayers(this.map, config)
      this.placesKey = null
    }

    const markerKey = JSON.stringify([incidents, stations])
    if (markerKey !== this.markerKey) {
      this.markerKey = markerKey
      this.incidents = incidents
      this.stations = stations
      this.draw()
    }

    // Only when places change, so somebody can move the map in between.
    this.places = [...incidents, ...stations].map((p) => [p.lat, p.lon])
    const placesKey = JSON.stringify(this.places)
    if (placesKey !== this.placesKey) {
      this.placesKey = placesKey
      this.fit()
    }
  },

  draw() {
    if (!this.incidents) return
    this.markers.clearLayers()
    for (const s of this.stations) {
      const head = `<div class="ers-station">${escapeHtml(s.short || s.name.slice(0, 2))}</div>`
      L.marker([s.lat, s.lon], {icon: screenIcon(head, s.teams), zIndexOffset: -500, interactive: false}).addTo(this.markers)
    }
    // The page is scaled to the TV, and so are the pins.
    const distance = 3 * parseFloat(getComputedStyle(document.documentElement).fontSize)
    const groups = groupIncidents(this.map, this.incidents, distance)
    groups.forEach((group, i) => {
      const [m] = group
      const head = group.length > 1 ? groupHtml(group) : `<div class="tv-pin">${pinHtml(m)}</div>`
      const icon = screenIcon(head, group.flatMap((m) => m.teams))
      L.marker([m.lat, m.lon], {icon, zIndexOffset: (groups.length - i) * 1000, interactive: false}).addTo(this.markers)
    })
  },

  fit() {
    if (this.places?.length) {
      this.map.fitBounds(L.latLngBounds(this.places), {padding: [90, 90], maxZoom: 16, animate: false})
    } else if (this.config) {
      this.map.setView(this.config.center, this.config.zoom)
    }
  },

  destroyed() {
    this.resizeObserver?.disconnect()
    this.map?.remove()
  },
}

// Full screen button, and keeps the display awake where the browser allows it
// (wake lock only exists on https and localhost).
export const BigScreen = {
  mounted() {
    this.el.addEventListener("click", (e) => {
      if (!e.target.closest("[data-fullscreen]")) return
      if (document.fullscreenElement) document.exitFullscreen()
      else document.documentElement.requestFullscreen?.().catch(() => {})
    })
    this.keepAwake = () => {
      if (document.visibilityState === "visible") navigator.wakeLock?.request("screen").then((l) => (this.lock = l), () => {})
    }
    this.keepAwake()
    document.addEventListener("visibilitychange", this.keepAwake)
  },
  destroyed() {
    document.removeEventListener("visibilitychange", this.keepAwake)
    this.lock?.release()
  },
}

// Nobody scrolls on a TV: a list that does not fit moves on page by page.
// Pauses for a minute after somebody scrolls it by hand.
export const AutoPage = {
  mounted() {
    this.pausedUntil = 0
    for (const type of ["wheel", "pointerdown", "touchstart"]) {
      this.el.addEventListener(type, () => (this.pausedUntil = Date.now() + 60000), {passive: true})
    }
    this.timer = setInterval(() => {
      const {scrollTop, clientHeight, scrollHeight} = this.el
      if (Date.now() < this.pausedUntil || scrollHeight <= clientHeight + 2) return
      const atEnd = scrollTop + clientHeight >= scrollHeight - 2
      const behavior = globalThis.matchMedia?.("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth"
      this.el.scrollTo({top: atEnd ? 0 : scrollTop + clientHeight * 0.85, behavior})
    }, 10000)
  },
  destroyed() {
    clearInterval(this.timer)
  },
}

export const Clock = {
  mounted() {
    const tick = () => {
      this.el.textContent = new Date().toLocaleTimeString("de-CH", {hour: "2-digit", minute: "2-digit", second: "2-digit"})
    }
    tick()
    this.timer = setInterval(tick, 1000)
  },
  destroyed() {
    clearInterval(this.timer)
  },
}

// Notifications for a crew's phone while its page is closed (EmergencyResponse.Push).
// The element shows the child for its data-state: "off" (can be turned on), "on",
// "denied" (blocked in the browser), "failed", "home-screen" (an iPhone, where the page
// has to be on the Home Screen first), or nothing where the browser cannot do it.
const pushSupported = () =>
  "serviceWorker" in navigator && "PushManager" in window && "Notification" in window

const keyBytes = (base64url) => {
  const base64 = base64url.replace(/-/g, "+").replace(/_/g, "/")
  return Uint8Array.from(atob(base64), (c) => c.charCodeAt(0))
}

const sameKey = (buffer, bytes) => {
  if (!buffer) return false
  const other = new Uint8Array(buffer)
  return other.length === bytes.length && other.every((b, i) => b === bytes[i])
}

const pushSubscription = async () => {
  const registration = await navigator.serviceWorker.getRegistration("/")
  return registration ? registration.pushManager.getSubscription() : null
}

// Ends this browser's subscription; the server forgets it with the phone.
export const endPush = async () => {
  if (!pushSupported()) return
  try {
    await (await pushSubscription())?.unsubscribe()
  } catch (_) {
    // Nothing to end.
  }
}

export const Push = {
  mounted() {
    this.el.addEventListener("click", (e) => {
      const action = e.target.closest("[data-push]")?.dataset.push
      if (action === "on") this.turnOn()
      if (action === "off") this.turnOff()
    })
    this.approved = this.isApproved()
    this.check()
  },

  // A patch of the page takes the state off the element again.
  updated() {
    this.show(this.state)
    if (this.approved !== this.isApproved()) {
      this.approved = this.isApproved()
      this.check()
    }
  },

  isApproved() {
    return this.el.dataset.approved !== undefined
  },

  show(state) {
    this.state = state
    if (state) this.el.dataset.state = state
    else delete this.el.dataset.state
  },

  check() {
    if (!pushSupported()) {
      // Without HTTPS no browser can do it, on the Home Screen or not.
      if (!window.isSecureContext) return this.show(null)
      const apple = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1)
      const standalone = navigator.standalone || matchMedia("(display-mode: standalone)").matches
      return this.show(apple && !standalone ? "home-screen" : null)
    }
    if (!this.approved) return this.show(null)
    if (Notification.permission === "denied") return this.show("denied")
    // Allowed earlier: the subscription is sent again, as browsers renew it.
    if (Notification.permission === "granted" && localStorage.getItem("ers:push") !== "off") return this.subscribe()
    this.show("off")
  },

  async turnOn() {
    let permission
    try {
      permission = await Notification.requestPermission()
    } catch (_) {
      return this.show("failed")
    }
    if (permission !== "granted") return this.show(permission === "denied" ? "denied" : "off")
    localStorage.removeItem("ers:push")
    this.subscribe()
  },

  async subscribe() {
    try {
      const key = keyBytes(this.el.dataset.key)
      await navigator.serviceWorker.register("/sw.js")
      const registration = await navigator.serviceWorker.ready
      let subscription = await registration.pushManager.getSubscription()
      // Made for another server key, e.g. after the server was set up anew.
      if (subscription && !sameKey(subscription.options.applicationServerKey, key)) {
        await subscription.unsubscribe()
        subscription = null
      }
      subscription ||= await registration.pushManager.subscribe({userVisibleOnly: true, applicationServerKey: key})
      this.pushEvent("push_subscribe", {subscription: subscription.toJSON()}, (reply) => this.show(reply.ok ? "on" : "failed"))
    } catch (_) {
      this.show("failed")
    }
  },

  async turnOff() {
    localStorage.setItem("ers:push", "off")
    await endPush()
    this.pushEvent("push_unsubscribe", {}, () => {})
    this.show("off")
  },
}

const FOCUSABLE = "a[href], button, input:not([type=hidden]), select, textarea, [tabindex]"

// What opened the dialog. It stays while one dialog replaces another (settings → firehouse).
let opener = null

// Keeps the keyboard in an open dialog, and gives the focus back when it closes.
export const Dialog = {
  mounted() {
    const active = document.activeElement
    if (active && active !== document.body && !active.closest("[role=dialog]")) opener = active
    // A field with phx-mounted={JS.focus()} takes the focus after this.
    if (!this.el.contains(active)) this.panel().focus({preventScroll: true})
    this.onKeydown = (e) => this.keepInside(e)
    document.addEventListener("keydown", this.onKeydown)
  },

  panel() {
    return this.el.querySelector("[data-dialog-panel]") || this.focusable()[0] || this.el
  },

  focusable() {
    return [...this.el.querySelectorAll(FOCUSABLE)].filter(
      (el) => !el.disabled && el.tabIndex >= 0 && el.getClientRects().length > 0,
    )
  },

  keepInside(e) {
    if (e.key !== "Tab") return
    const dialogs = document.querySelectorAll("[role=dialog]")
    if (dialogs[dialogs.length - 1] !== this.el) return
    const all = this.focusable()
    if (!all.length) return e.preventDefault()
    const at = all.indexOf(document.activeElement)
    const inside = this.el.contains(document.activeElement)
    const leaves = e.shiftKey ? at <= 0 : at === all.length - 1 || !inside
    // On something inside that is not in the list (the panel itself) Tab goes on by itself.
    if (!leaves) return
    e.preventDefault()
    all[e.shiftKey ? all.length - 1 : 0].focus()
  },

  destroyed() {
    document.removeEventListener("keydown", this.onKeydown)
    // Later, as the next dialog may be about to be mounted.
    setTimeout(() => {
      if (document.querySelector("[role=dialog]") || !opener) return
      // The page may have replaced the element in the meantime.
      const el = opener.isConnected ? opener : document.getElementById(opener.id)
      opener = null
      if (document.activeElement === document.body) el?.focus({preventScroll: true})
    }, 0)
  },
}

// Some selects act as soon as something is chosen. In several browsers the arrow keys and
// letters choose without opening the list: the first press would already send a unit off.
// So these keys open the list, where Enter chooses.
export const openListFirst = (e) => {
  const select = e.target.closest?.("select[data-instant]")
  if (!select?.showPicker || e.ctrlKey || e.metaKey || e.altKey) return
  if (!["ArrowDown", "ArrowUp", "Home", "End", "PageDown", "PageUp"].includes(e.key) && e.key.length !== 1) return
  e.preventDefault()
  try {
    select.showPicker()
  } catch (_) {
    // Not allowed right now; a click still opens it.
  }
}
