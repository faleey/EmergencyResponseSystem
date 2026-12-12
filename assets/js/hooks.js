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

// Adds base layer + optional overlay described by EmergencyResponseWeb.MapConfig.
const addLayers = (map, config) => {
  const layers = []
  const {url, attribution, maxNativeZoom, maxZoom} = config.base
  layers.push(L.tileLayer(url, {attribution, maxNativeZoom, maxZoom}).addTo(map))
  if (config.overlay && config.overlay.url) {
    layers.push(
      L.tileLayer(config.overlay.url, {opacity: config.overlay.opacity ?? 0.6, maxZoom: 20}).addTo(map),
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

const incidentIcon = (m) =>
  L.divIcon({
    className: "ers-marker",
    html: `<div class="ers-pin${m.done ? " ers-pin-done" : ""}" style="--pin:${escapeHtml(m.color)}"><span>${escapeHtml(m.number)}</span></div>`,
    iconSize: [32, 32],
    iconAnchor: [16, 16],
    popupAnchor: [0, -16],
  })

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

export const OpsMap = {
  mounted() {
    this.markers = new Map()
    this.markerKeys = new Map()
    this.layers = []
    this.layerKey = null
    this.labels = {open: "Open", teams: "Teams"}
    this.map = L.map(this.el, {zoomSnap: 0.5})
    watchSize(this)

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

    this.handleEvent("map:data", (data) => this.update(data))
    this.handleEvent("map:focus", ({id}) => setTimeout(() => this.focus(id), 80))
    this.pushEvent("map_ready", {}, (data) => this.update(data))
  },

  update({config, markers, stations, labels}) {
    if (labels) this.labels = labels
    this.applyConfig(config)
    this.updateStations(stations || [])

    const seen = new Set()
    for (const m of markers) {
      seen.add(m.id)
      const key = JSON.stringify(m)
      let marker = this.markers.get(m.id)
      if (!marker) {
        marker = L.marker([m.lat, m.lon], {icon: incidentIcon(m), zIndexOffset: m.done ? -1000 : 0})
          .bindPopup(popupHtml(m, this.labels))
          .addTo(this.map)
        this.markers.set(m.id, marker)
      } else if (this.markerKeys.get(m.id) !== key) {
        marker.setLatLng([m.lat, m.lon])
        marker.setIcon(incidentIcon(m))
        marker.setZIndexOffset(m.done ? -1000 : 0)
        marker.setPopupContent(popupHtml(m, this.labels))
      }
      this.markerKeys.set(m.id, key)
    }

    for (const [id, marker] of this.markers) {
      if (!seen.has(id)) {
        marker.remove()
        this.markers.delete(id)
        this.markerKeys.delete(id)
      }
    }

    // On first load, show all incidents if there are any.
    if (!this.fitted && markers.length > 0) {
      this.fitted = true
      const bounds = L.latLngBounds(markers.map((m) => [m.lat, m.lon]))
      this.map.fitBounds(bounds.pad(0.2), {maxZoom: 16})
    }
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
      this.viewSet = true
      this.map.setView(config.center, config.zoom)
    }
    if (key === this.layerKey) return
    this.layerKey = key
    this.layers.forEach((layer) => layer.remove())
    this.layers = addLayers(this.map, config)
  },

  focus(id) {
    const marker = this.markers.get(id)
    if (!marker) return
    this.map.invalidateSize()
    this.map.setView(marker.getLatLng(), Math.max(this.map.getZoom(), 16))
    marker.openPopup()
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
    const {config, lat, lon, color, number} = this.el.dataset
    const at = [parseFloat(lat), parseFloat(lon)]
    this.map = L.map(this.el, {zoomSnap: 0.5}).setView(at, 16)
    addLayers(this.map, JSON.parse(config))
    L.marker(at, {icon: incidentIcon({number, color, done: false}), interactive: false}).addTo(this.map)
    watchSize(this)
  },
  destroyed() {
    this.resizeObserver?.disconnect()
    this.map?.remove()
  },
}

// Map on the big screen: incidents with the units assigned to them, and
// firehouses with their available units. Zooms so that everything is visible.
const unitChips = (units) =>
  units.map((u) => `<span class="tv-unit" style="--unit:${escapeHtml(u.color)}">${escapeHtml(u.name)}</span>`).join("")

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
      this.markers.clearLayers()
      for (const s of stations) {
        const head = `<div class="ers-station">${escapeHtml(s.short || s.name.slice(0, 2))}</div>`
        L.marker([s.lat, s.lon], {icon: screenIcon(head, s.teams), zIndexOffset: -500, interactive: false}).addTo(this.markers)
      }
      for (const m of incidents) {
        const head = `<div class="ers-pin" style="--pin:${escapeHtml(m.color)}"><span>${escapeHtml(m.number)}</span></div>`
        L.marker([m.lat, m.lon], {icon: screenIcon(head, m.teams), interactive: false}).addTo(this.markers)
      }
    }

    // Only when places change, so somebody can move the map in between.
    this.places = [...incidents, ...stations].map((p) => [p.lat, p.lon])
    const placesKey = JSON.stringify(this.places)
    if (placesKey !== this.placesKey) {
      this.placesKey = placesKey
      this.fit()
    }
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
      this.el.scrollTo({top: atEnd ? 0 : scrollTop + clientHeight * 0.85, behavior: "smooth"})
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
