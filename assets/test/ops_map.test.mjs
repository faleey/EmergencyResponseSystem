import {beforeEach, describe, mock, test} from "node:test"
import assert from "node:assert/strict"
import {OpsMap} from "../js/hooks.js"
import {browser, config, FakeElement, incident, labels, lastMap, mount, pushedOf} from "./helpers.mjs"

let page
beforeEach(() => (page = browser()))

const data = (markers, overrides = {}) => ({config: config(), markers, stations: [], labels, ...overrides})
const board = (markers, overrides) => mount(OpsMap, new FakeElement(), {map_ready: data(markers, overrides)})
const markers = (hook) => [...hook.shown.values()].map((shown) => shown.marker)
const markerOf = (hook, id) => [...hook.shown.values()].find(({group}) => group.some((m) => m.id === id)).marker

describe("pins", () => {
  test("asks the server for the map and shows a pin with a popup for each incident", () => {
    const [a, b] = [incident({title: "Keller"}), incident({lat: 47.05, teams: ["TLF", "MZF"]})]
    const hook = board([a, b])

    assert.deepEqual(pushedOf(hook, "map_ready"), [{}])
    assert.equal(markers(hook).length, 2)
    assert.deepEqual(markerOf(hook, a.id).at, {lat: a.lat, lng: a.lon})
    assert.match(markerOf(hook, a.id).icon.html, new RegExp(`ers-pin-number">${a.number}<`))
    assert.match(markerOf(hook, a.id).popup.html, /Keller/)
    assert.match(markerOf(hook, a.id).popup.html, new RegExp(`data-open-incident="${a.id}"`))
    assert.doesNotMatch(markerOf(hook, a.id).popup.html, /Units:/)
    assert.match(markerOf(hook, b.id).popup.html, /Units: TLF, MZF/)
  })

  test("text from the board cannot bring its own HTML into a pin or popup", () => {
    const evil = `<img src=x onerror="alert(1)">`
    const a = incident({title: evil, address: evil, type: evil, status: evil, teams: [evil], icon: evil, color: `red" onclick="x`})
    const marker = markerOf(board([a]), a.id)

    for (const html of [marker.icon.html, marker.popup.html]) {
      assert.doesNotMatch(html, /<img/)
      assert.doesNotMatch(html, /red" onclick/)
    }
    assert.match(marker.popup.html, /&lt;img src=x onerror=&quot;alert\(1\)&quot;&gt;/)
  })

  test("a closed incident's pin is marked as done", () => {
    const [open, done] = [incident(), incident({lat: 47.05, done: true})]
    const hook = board([open, done])

    assert.match(markerOf(hook, done.id).icon.html, /ers-pin-done/)
    assert.doesNotMatch(markerOf(hook, open.id).icon.html, /ers-pin-done/)
  })

  test("the most urgent incident, which comes first, is on top", () => {
    const [first, second] = [incident(), incident({lat: 47.05})]
    const hook = board([first, second])

    assert.ok(markerOf(hook, first.id).zIndexOffset > markerOf(hook, second.id).zIndexOffset)
  })

  test("an update keeps the pins that did not change, so an open popup stays open", () => {
    const [a, b] = [incident({title: "Keller"}), incident({lat: 47.05})]
    const hook = board([a, b])
    const [markerA, markerB] = [markerOf(hook, a.id), markerOf(hook, b.id)]
    const iconB = markerB.icon

    hook.handlers["map:data"](data([{...a, title: "Keller, 30 cm"}, b]))

    assert.equal(markerOf(hook, a.id), markerA)
    assert.equal(markerA.popupsBound, 1)
    assert.match(markerA.popup.html, /Keller, 30 cm/)
    assert.equal(markerB.icon, iconB)
  })

  test("an incident that is gone loses its pin", () => {
    const [a, b] = [incident(), incident({lat: 47.05})]
    const hook = board([a, b])
    const gone = markerOf(hook, b.id)

    hook.handlers["map:data"](data([a]))

    assert.equal(markers(hook).length, 1)
    assert.ok(!lastMap().layers.has(gone))
  })

  test("the button in a popup opens the incident", () => {
    const hook = board([incident()])
    const button = new FakeElement("button", {openIncident: "7"})
    const inside = new FakeElement("strong")
    inside.parent = button

    hook.el.emit("click", inside)
    hook.el.emit("click", new FakeElement("div"))

    assert.deepEqual(pushedOf(hook, "open_incident"), [{id: "7"}])
  })
})

describe("incidents close to each other", () => {
  // At zoom 14 a pixel is about 6.5 m here: 0.0003° (33 m) is one group, 0.05° is not.
  const near = (overrides = {}) => [incident(overrides), incident({lat: 47.0003, ...overrides})]

  test("share one pin with their number, in the colour of the most urgent", () => {
    const [a, b] = [incident({color: "#111111"}), incident({lat: 47.0003, color: "#222222"})]
    const far = incident({lat: 47.05})
    const hook = board([a, b, far])

    assert.equal(markers(hook).length, 2)
    assert.equal(markerOf(hook, a.id), markerOf(hook, b.id))
    assert.match(markerOf(hook, a.id).icon.html, /ers-group" style="--pin:#111111">2</)
    assert.match(markerOf(hook, far.id).icon.html, /ers-pin/)
  })

  test("open and closed incidents are never in one group", () => {
    const [open, done] = [incident(), incident({lat: 47.0003, done: true})]
    const hook = board([open, done])

    assert.equal(markers(hook).length, 2)
  })

  test("a click on the group zooms in just until it falls apart", () => {
    const [a, b] = near()
    const hook = board([a, b])
    const map = lastMap()
    const group = markerOf(hook, a.id)

    assert.equal(group.popup, null)
    group.fire("click")

    // 33 m are 41 pixels at zoom 17 and 58 at 17.5; a pin needs 44.
    assert.equal(map.zoom, 17.5)
    assert.equal(hook.following, false)
    assert.notEqual(markerOf(hook, a.id), markerOf(hook, b.id))
    assert.match(markerOf(hook, b.id).popup.html, new RegExp(`data-open-incident="${b.id}"`))
  })

  test("incidents at the same place cannot be separated and get a list instead", () => {
    const [a, b] = [incident({title: "Keller"}), incident({title: "<b>Garage</b>"})]
    const hook = board([a, b])
    const map = lastMap()
    const zoom = map.zoom
    const group = markerOf(hook, a.id)

    group.fire("click")

    assert.equal(map.zoom, zoom)
    assert.match(group.popup.html, /2 incidents/)
    assert.match(group.popup.html, new RegExp(`data-open-incident="${a.id}"`))
    assert.match(group.popup.html, new RegExp(`data-open-incident="${b.id}"`))
    assert.match(group.popup.html, /&lt;b&gt;Garage/)
  })

  test("zooming regroups the pins", () => {
    const [a, b] = near()
    const hook = board([a, b])

    lastMap().setView([47.0, 8.0], 18)
    assert.equal(markers(hook).length, 2)

    lastMap().setView([47.0, 8.0], 14)
    assert.equal(markers(hook).length, 1)
  })
})

describe("following", () => {
  const places = (fit) => fit.bounds.points.map((p) => p.lat)

  test("shows all open incidents, without counting its own move as somebody's", () => {
    const [open, other, done] = [incident(), incident({lat: 47.05}), incident({lat: 47.2, done: true})]
    const hook = board([open, other, done])
    const map = lastMap()

    assert.equal(map.fits.length, 1)
    assert.deepEqual(places(map.fits[0]), [47.0, 47.05])
    assert.equal(map.fits[0].options.maxZoom, 16)
    assert.equal(hook.following, true)
    assert.ok(hook.showAll.classList.contains("ers-show-all-on"))
  })

  test("shows the closed incidents when nothing is open", () => {
    board([incident({done: true}), incident({lat: 47.05, done: true})])

    assert.deepEqual(places(lastMap().fits[0]), [47.0, 47.05])
  })

  test("a new place moves the map, a changed text does not", () => {
    const a = incident()
    const hook = board([a])
    const map = lastMap()

    hook.handlers["map:data"](data([{...a, title: "Other"}]))
    assert.equal(map.fits.length, 1)

    hook.handlers["map:data"](data([a, incident({lat: 47.05})]))
    assert.equal(map.fits.length, 2)
  })

  test("stops once somebody moves the map, until they ask to see all again", () => {
    const a = incident()
    const hook = board([a])
    const map = lastMap()

    map.fire("movestart")
    assert.equal(hook.following, false)
    assert.ok(!hook.showAll.classList.contains("ers-show-all-on"))

    hook.handlers["map:data"](data([a, incident({lat: 47.05})]))
    page.resize()
    assert.equal(map.fits.length, 1)

    hook.showAll.emit("click")
    assert.equal(hook.following, true)
    assert.equal(map.fits.length, 2)
    assert.equal(map.popupsClosed, 1)
    assert.equal(hook.showAll.attributes["aria-label"], "Show all")
  })

  test("waits while the map has no size, as in a hidden tab on a phone", () => {
    const hook = mount(OpsMap)
    const map = lastMap()
    map.size = {x: 0, y: 0}

    hook.handlers["map:data"](data([incident()]))
    assert.equal(map.fits.length, 0)

    map.size = {x: 400, y: 300}
    page.resize()
    assert.equal(map.fits.length, 1)
    assert.ok(map.invalidated > 0)
  })

  test("an empty board stays at the configured place", () => {
    board([])
    const map = lastMap()

    assert.equal(map.fits.length, 0)
    assert.deepEqual(map.center, {lat: 47.0, lng: 8.0})
    assert.equal(map.zoom, 14)
  })
})

describe("the view", () => {
  test("tells the server where the map is, once it rests", () => {
    const hook = board([])
    const map = lastMap()
    mock.timers.tick(500)
    hook.pushed.length = 0

    map.setView([47.11111111, 8.22222222], 13)
    mock.timers.tick(300)
    map.setView([47.12345678, 8.98765432], 14.5)
    mock.timers.tick(499)
    assert.deepEqual(pushedOf(hook, "map_moved"), [])

    mock.timers.tick(1)
    assert.deepEqual(pushedOf(hook, "map_moved"), [{lat: 47.123457, lon: 8.987654, zoom: 15}])
  })

  test("goes to an incident opened in the list and shows its popup", () => {
    const [a, far] = [incident(), incident({lat: 47.05})]
    const hook = board([a, far])
    const map = lastMap()

    hook.handlers["map:focus"]({id: far.id})
    assert.equal(markerOf(hook, far.id).popupOpen, false)
    mock.timers.tick(80)

    assert.deepEqual(map.center, {lat: 47.05, lng: 8.0})
    assert.equal(map.zoom, 16)
    assert.equal(hook.following, false)
    assert.equal(markerOf(hook, far.id).popupOpen, true)
    assert.equal(markerOf(hook, a.id).popupOpen, false)
  })

  test("zooms in further when the incident would still be in a group", () => {
    const [a, b] = [incident(), incident({lat: 47.0003})]
    const hook = board([a, b])

    hook.handlers["map:focus"]({id: b.id})
    mock.timers.tick(80)

    assert.equal(lastMap().zoom, 18)
    assert.notEqual(markerOf(hook, a.id), markerOf(hook, b.id))
    assert.equal(markerOf(hook, b.id).popupOpen, true)
  })

  test("an incident that is no longer on the map is ignored", () => {
    const hook = board([incident()])

    hook.handlers["map:focus"]({id: 999})
    mock.timers.tick(80)

    assert.equal(hook.following, true)
  })

  test("keeps the place somebody chose when the settings change the background", () => {
    const a = incident()
    const hook = board([a])
    const map = lastMap()
    const [background] = hook.layers
    map.setView([47.3, 8.3], 12)

    hook.handlers["map:data"](data([a]))
    assert.deepEqual(hook.layers, [background])

    const overlay = {url: "https://overlay.example/{z}/{x}/{y}.png"}
    hook.handlers["map:data"](data([a], {config: config({center: [46.0, 7.0], overlay})}))

    assert.ok(!map.layers.has(background))
    assert.deepEqual(hook.layers.map((l) => l.url), [config().base.url, overlay.url])
    assert.equal(hook.layers[1].options.opacity, 0.6)
    assert.equal(map.maxZoom, 20)
    assert.deepEqual(map.center, {lat: 47.3, lng: 8.3})
  })

  test("shows the firehouses with their short name", () => {
    const stations = [
      {lat: 47.01, lon: 8.01, name: "Musterdorf", short: "MD"},
      {lat: 47.02, lon: 8.02, name: "<Beispielwil>", short: null},
    ]
    const hook = board([], {stations})
    const [first, second] = [...hook.stationLayer.layers]

    assert.match(first.icon.html, />MD</)
    assert.equal(first.tooltip, "Firehouse Musterdorf")
    assert.match(second.icon.html, />&lt;B</)
    assert.equal(second.tooltip, "Firehouse &lt;Beispielwil&gt;")
  })

  test("leaves nothing behind when the page goes", () => {
    const hook = board([incident()])
    hook.destroyed()

    assert.equal(lastMap().removed, true)
    assert.ok(page.observers.every((o) => !o.connected))
  })
})

describe("with the keyboard", () => {
  const enter = (marker) => {
    marker.fire("keypress", {originalEvent: {key: "Enter"}})
    mock.timers.tick(1)
  }

  test("pins and groups have a name a screen reader can say", () => {
    const [a, b, c] = [incident({title: "Keller"}), incident({lat: 47.05}), incident({lat: 47.0503})]
    const hook = board([a, b, c])

    assert.equal(markerOf(hook, a.id).element.attributes["aria-label"], `#${a.number} Keller`)
    assert.equal(markerOf(hook, b.id).element.attributes["aria-label"], "2 incidents")

    hook.handlers["map:data"](data([{...a, title: "Garage"}, b, c]))
    assert.equal(markerOf(hook, a.id).element.attributes["aria-label"], `#${a.number} Garage`)
  })

  test("Enter on a pin goes to the button in its popup, closing it goes back", () => {
    const a = incident()
    const marker = markerOf(board([a]), a.id)

    enter(marker)
    assert.equal(document.activeElement, marker.popup.button)

    marker.fire("popupclose")
    assert.equal(document.activeElement, marker.element)
  })

  test("a popup opened and closed with the mouse does not move the focus", () => {
    const a = incident()
    const marker = markerOf(board([a]), a.id)
    const elsewhere = new FakeElement("input")
    elsewhere.focus()

    marker.fire("click")
    marker.fire("popupclose")
    assert.equal(document.activeElement, elsewhere)
  })

  test("Enter on a group zooms in on it, other keys do not", () => {
    const [a, b] = [incident(), incident({lat: 47.0003})]
    const hook = board([a, b])
    const group = markerOf(hook, a.id)

    group.fire("keypress", {originalEvent: {key: "a"}})
    assert.equal(markers(hook).length, 1)

    enter(group)
    assert.equal(markers(hook).length, 2)
    assert.equal(document.activeElement, hook.el)
  })

  test("Escape closes the popup", () => {
    const hook = board([incident()])
    hook.el.emit("keydown", hook.el, {key: "Escape"})

    assert.equal(lastMap().popupsClosed, 1)
  })
})
