import {mock} from "node:test"
import {FakeElement, maps} from "./fake_leaflet.mjs"

export {FakeElement}

// The parts of a browser the hooks reach for, new for every test.
export const browser = ({visibilityState = "visible", wakeLock} = {}) => {
  mock.timers.reset()
  mock.timers.enable({apis: ["setTimeout", "setInterval", "Date"], now: 0})
  maps.length = 0

  const observers = []
  globalThis.ResizeObserver = class {
    constructor(callback) {
      this.callback = callback
      this.connected = true
      observers.push(this)
    }
    observe(el) {
      this.el = el
    }
    disconnect() {
      this.connected = false
    }
  }

  const elements = {}
  const document = new FakeElement("document")
  Object.assign(document, {
    elements,
    visibilityState,
    fullscreenElement: null,
    fullscreenExits: 0,
    documentElement: new FakeElement("html"),
    getElementById: (id) => elements[id] || null,
    exitFullscreen: () => document.fullscreenExits++,
  })
  globalThis.document = document
  globalThis.getComputedStyle = () => ({fontSize: "16px"})
  Object.defineProperty(globalThis, "navigator", {value: {wakeLock}, configurable: true, writable: true})

  return {document, observers, resize: () => observers.forEach((o) => o.connected && o.callback())}
}

// Mounts a hook as LiveView does. `replies` are the server's answers to pushed events.
export const mount = (hook, el = new FakeElement(), replies = {}) => {
  const h = Object.create(hook)
  h.el = el
  h.pushed = []
  h.handlers = {}
  h.pushEvent = (name, payload, reply) => {
    h.pushed.push([name, payload])
    if (reply && replies[name]) reply(replies[name])
  }
  h.handleEvent = (name, fn) => (h.handlers[name] = fn)
  h.mounted()
  return h
}

export const pushedOf = (hook, name) => hook.pushed.filter(([n]) => n === name).map(([, payload]) => payload)

export const lastMap = () => maps.at(-1)

export const config = (overrides = {}) => ({
  base: {url: "https://tiles.example/{z}/{x}/{y}.png", attribution: "Example", maxNativeZoom: 18, maxZoom: 20},
  overlay: null,
  center: [47.0, 8.0],
  zoom: 14,
  ...overrides,
})

export const labels = {teams: "Units", open: "Open", incidents: "incidents", show_all: "Show all", station: "Firehouse"}

let number = 0
export const incident = (overrides = {}) => {
  number++
  return {
    id: number,
    number,
    lat: 47.0,
    lon: 8.0,
    color: "#dc2626",
    icon: "💧",
    done: false,
    type: "Water in building",
    title: `Incident ${number}`,
    address: "Hauptstrasse 1",
    status: "Open",
    teams: [],
    ...overrides,
  }
}
