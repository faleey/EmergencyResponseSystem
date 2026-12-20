// Stands in for Leaflet in the tests of the hooks: no drawing, but the same events and
// the same projection (Web Mercator), and it remembers what the hooks asked for.

const listeners = () => ({
  handlers: {},
  on(names, fn) {
    for (const name of names.split(" ")) (this.handlers[name] ||= []).push(fn)
    return this
  },
  fire(name, event = {}) {
    for (const fn of this.handlers[name] || []) fn(event)
    return this
  },
})

const latLng = (p) => (Array.isArray(p) ? {lat: p[0], lng: p[1]} : {lat: p.lat, lng: p.lng ?? p.lon})

const point = (x, y) => ({x, y, distanceTo: (other) => Math.hypot(other.x - x, other.y - y)})

// Every map the hooks made, newest last.
export const maps = []

export const map = (el, options = {}) => {
  const m = {
    ...listeners(),
    el,
    options,
    layers: new Set(),
    controls: [],
    size: {x: 800, y: 600},
    boundsZoom: 15,
    views: [],
    fits: [],
    invalidated: 0,
    removed: false,
    popupsClosed: 0,
    getCenter: () => m.center,
    getZoom: () => m.zoom,
    getSize: () => m.size,
    getBoundsZoom: () => m.boundsZoom,
    setMaxZoom(zoom) {
      m.maxZoom = zoom
      return m
    },
    invalidateSize() {
      m.invalidated++
      return m
    },
    closePopup() {
      m.popupsClosed++
      return m
    },
    project([lat, lon], zoom = m.zoom) {
      const scale = 256 * 2 ** zoom
      const phi = (lat * Math.PI) / 180
      return point(((lon + 180) / 360) * scale, ((1 - Math.log(Math.tan(phi) + 1 / Math.cos(phi)) / Math.PI) / 2) * scale)
    },
    // As Leaflet does, a change of the view tells its listeners, also when the hook asked for it.
    move(center, zoom) {
      const zoomed = zoom !== undefined && zoom !== m.zoom
      m.fire("movestart")
      if (zoomed) m.fire("zoomstart")
      m.center = latLng(center)
      if (zoom !== undefined) m.zoom = zoom
      if (zoomed) m.fire("zoomend")
      m.fire("moveend")
      return m
    },
    setView(center, zoom, viewOptions) {
      m.views.push({center: latLng(center), zoom, options: viewOptions})
      return m.move(center, zoom)
    },
    fitBounds(bounds, fitOptions) {
      m.fits.push({bounds, options: fitOptions})
      return m.move(bounds.getCenter())
    },
    remove() {
      m.removed = true
    },
  }
  maps.push(m)
  return m
}

const layer = (fields) => {
  const l = {
    ...fields,
    addTo(target) {
      l.on_ = target
      target.layers.add(l)
      return l
    },
    remove() {
      l.on_?.layers.delete(l)
      l.on_ = null
      return l
    },
  }
  return l
}

export const tileLayer = (url, options) => layer({url, options})

export const divIcon = (options) => options

export const marker = (at, options = {}) => {
  const m = layer({
    ...listeners(),
    at: latLng(at),
    options,
    icon: options.icon,
    popup: null,
    popupsBound: 0,
    popupOpen: false,
    element: new FakeElement("div"),
    getElement: () => m.element,
    getLatLng: () => m.at,
    setLatLng(p) {
      m.at = latLng(p)
      return m
    },
    setIcon(icon) {
      m.icon = icon
      return m
    },
    setZIndexOffset(offset) {
      m.zIndexOffset = offset
      return m
    },
    getPopup: () => m.popup,
    bindPopup(html, popupOptions) {
      m.popup = {html, options: popupOptions, button: new FakeElement("button")}
      m.popup.getElement = () => ({querySelector: () => m.popup.button})
      m.popupsBound++
      return m
    },
    setPopupContent(html) {
      m.popup.html = html
      return m
    },
    openPopup() {
      m.popupOpen = true
      return m
    },
    bindTooltip(html) {
      m.tooltip = html
      return m
    },
  })
  return m
}

export const layerGroup = (members = []) => {
  const group = layer({
    layers: new Set(members),
    clearLayers() {
      group.layers.clear()
      return group
    },
  })
  return group
}

export const latLngBounds = (places) => {
  const points = places.map(latLng)
  const bounds = {
    points,
    pad: () => bounds,
    getCenter: () => ({
      lat: points.reduce((sum, p) => sum + p.lat, 0) / points.length,
      lng: points.reduce((sum, p) => sum + p.lng, 0) / points.length,
    }),
  }
  return bounds
}

export const control = (options) => {
  const c = {
    options,
    addTo(target) {
      c.element = c.onAdd(target)
      target.controls.push(c)
      return c
    },
  }
  return c
}

export const DomUtil = {
  create(tag, className, parent) {
    const el = new FakeElement(tag)
    for (const name of className.split(" ")) el.classList.toggle(name, true)
    if (parent) {
      el.parent = parent
      parent.children.push(el)
    }
    return el
  },
}

export const DomEvent = {disableClickPropagation() {}}

// As much of an element as the hooks use.
export class FakeElement {
  constructor(tag = "div", dataset = {}) {
    this.tag = tag
    this.dataset = dataset
    this.attributes = {}
    this.children = []
    this.handlers = {}
    const names = new Set()
    this.classList = {
      toggle: (name, on) => (on ? names.add(name) : names.delete(name)),
      contains: (name) => names.has(name),
    }
  }

  setAttribute(name, value) {
    this.attributes[name] = value
  }

  addEventListener(type, fn) {
    ;(this.handlers[type] ||= []).push(fn)
  }

  removeEventListener(type, fn) {
    this.handlers[type] = (this.handlers[type] || []).filter((f) => f !== fn)
  }

  dispatchEvent(event) {
    this.received = [...(this.received || []), event]
    for (const fn of this.handlers[event.type] || []) fn(event)
  }

  // An event of `type` that started at `target`, an element inside this one.
  emit(type, target = this, fields = {}) {
    const event = {type, target, prevented: false, preventDefault: () => (event.prevented = true), ...fields}
    for (const fn of this.handlers[type] || []) fn(event)
    return event
  }

  focus() {
    globalThis.document.activeElement = this
  }

  // Only `[data-some-name]`, which is all the hooks look for.
  closest(selector) {
    const key = selector.slice(6, -1).replace(/-(.)/g, (_, c) => c.toUpperCase())
    for (let el = this; el; el = el.parent) if (key in el.dataset) return el
    return null
  }
}
