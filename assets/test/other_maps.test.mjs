import {beforeEach, describe, test} from "node:test"
import assert from "node:assert/strict"
import {JobMap, LocationPicker, ScreenMap} from "../js/hooks.js"
import {browser, config, FakeElement, incident, lastMap, mount} from "./helpers.mjs"

let page
beforeEach(() => (page = browser()))

describe("LocationPicker", () => {
  const picker = (place = {lat: "", lon: ""}) => {
    page.document.elements.lat = new FakeElement("input")
    page.document.elements.lon = new FakeElement("input")
    const dataset = {config: JSON.stringify(config()), latInput: "lat", lonInput: "lon", ...place}
    return mount(LocationPicker, new FakeElement("div", dataset))
  }
  const inputs = () => [page.document.elements.lat, page.document.elements.lon]

  test("starts at the configured place without a pin", () => {
    const hook = picker()

    assert.deepEqual(lastMap().center, {lat: 47.0, lng: 8.0})
    assert.equal(lastMap().zoom, 14)
    assert.equal(hook.marker, undefined)
  })

  test("starts at the incident's place when it has one", () => {
    const hook = picker({lat: "47.2", lon: "8.2"})

    assert.deepEqual(lastMap().center, {lat: 47.2, lng: 8.2})
    assert.equal(lastMap().zoom, 17)
    assert.deepEqual(hook.marker.at, {lat: 47.2, lng: 8.2})
  })

  test("a click sets the pin and writes the place into the form", () => {
    const hook = picker()
    const [lat, lon] = inputs()

    lastMap().fire("click", {latlng: {lat: 47.12345678, lng: 8.98765432}})

    assert.deepEqual(hook.marker.at, {lat: 47.12345678, lng: 8.98765432})
    assert.equal(lat.value, 47.123457)
    assert.equal(lon.value, 8.987654)
    // LiveView's phx-change only notices an input event that bubbles to the form.
    assert.equal(lat.received.length, 1)
    assert.equal(lat.received[0].type, "input")
    assert.equal(lat.received[0].bubbles, true)
  })

  test("a second click moves the same pin", () => {
    const hook = picker()
    lastMap().fire("click", {latlng: {lat: 47.1, lng: 8.1}})
    const pin = hook.marker
    lastMap().fire("click", {latlng: {lat: 47.2, lng: 8.2}})

    assert.equal(hook.marker, pin)
    assert.deepEqual(pin.at, {lat: 47.2, lng: 8.2})
    assert.equal(inputs()[0].value, 47.2)
  })

  test("Enter on the map sets the place in its middle", () => {
    const hook = picker()
    lastMap().setView([47.4, 8.4], 16)

    const event = hook.el.emit("keydown", hook.el, {key: "Enter"})
    assert.deepEqual(hook.marker.at, {lat: 47.4, lng: 8.4})
    assert.deepEqual(inputs().map((i) => i.value), [47.4, 8.4])
    assert.equal(event.prevented, true)

    // Enter on one of the buttons in the map is that button's.
    lastMap().setView([47.5, 8.5], 16)
    assert.equal(hook.el.emit("keydown", new FakeElement("a"), {key: "Enter"}).prevented, false)
    assert.equal(inputs()[0].value, 47.4)
  })

  test("dragging the pin writes the new place", () => {
    const hook = picker({lat: "47.2", lon: "8.2"})

    assert.equal(hook.marker.options.draggable, true)
    hook.marker.setLatLng([47.25, 8.25])
    hook.marker.fire("dragend")

    assert.deepEqual(inputs().map((i) => i.value), [47.25, 8.25])
  })

  test("the address search sets the pin without writing, and can remove it", () => {
    const hook = picker()

    hook.handlers["picker:set"]({lat: 47.3, lon: 8.3})
    assert.deepEqual(hook.marker.at, {lat: 47.3, lng: 8.3})
    assert.deepEqual(lastMap().center, {lat: 47.3, lng: 8.3})
    assert.equal(lastMap().zoom, 17)
    assert.equal(inputs()[0].received, undefined)

    const pin = hook.marker
    hook.handlers["picker:clear"]()
    assert.equal(hook.marker, null)
    assert.ok(!lastMap().layers.has(pin))

    hook.handlers["picker:clear"]()
    lastMap().fire("click", {latlng: {lat: 47.1, lng: 8.1}})
    assert.notEqual(hook.marker, pin)
  })
})

describe("JobMap", () => {
  test("shows the crew's incident where it is", () => {
    const dataset = {config: JSON.stringify(config()), lat: "47.2", lon: "8.2", color: "#dc2626", number: "12", icon: "🌳"}
    const hook = mount(JobMap, new FakeElement("div", dataset))
    const map = lastMap()
    const pin = [...map.layers].find((l) => l.icon)

    assert.deepEqual(map.center, {lat: 47.2, lng: 8.2})
    assert.deepEqual(pin.at, {lat: 47.2, lng: 8.2})
    assert.match(pin.icon.html, /ers-pin-number">12</)
    assert.equal(pin.options.interactive, false)

    hook.destroyed()
    assert.equal(map.removed, true)
  })
})

describe("ScreenMap", () => {
  const unit = (name) => ({name, color: "#16a34a"})
  const data = (incidents, stations = []) => ({config: config(), incidents, stations})
  const screen = (incidents, stations) => mount(ScreenMap, new FakeElement(), {map_ready: data(incidents, stations)})
  const pins = (hook) => [...hook.markers.layers]

  test("shows each incident with the units on it", () => {
    const hook = screen([incident({number: 3, teams: [unit("TLF"), unit("<MZF>")]})])
    const [pin] = pins(hook)

    assert.match(pin.icon.html, /ers-pin-number">3</)
    assert.match(pin.icon.html, /tv-unit" style="--unit:#16a34a">TLF</)
    assert.match(pin.icon.html, />&lt;MZF&gt;</)
    assert.equal(pin.options.interactive, false)
  })

  test("names four units and counts the rest", () => {
    const teams = ["A", "B", "C", "D", "E", "F"].map(unit)
    const [pin] = pins(screen([incident({teams})]))

    assert.equal(pin.icon.html.match(/class="tv-unit"/g).length, 5)
    assert.match(pin.icon.html, />D</)
    assert.doesNotMatch(pin.icon.html, />E</)
    assert.match(pin.icon.html, />\+2</)
  })

  test("a group has the units of all its incidents", () => {
    const hook = screen([incident({teams: [unit("TLF")]}), incident({lat: 47.0003, teams: [unit("MZF")]})])
    const [pin] = pins(hook)

    assert.equal(pins(hook).length, 1)
    assert.match(pin.icon.html, /ers-group[^>]*>2</)
    assert.match(pin.icon.html, />TLF<.*>MZF</)
  })

  test("shows the firehouses with the units waiting there", () => {
    const station = {lat: 47.01, lon: 8.01, name: "Musterdorf", short: "", teams: [unit("TLF")]}
    const [pin] = pins(screen([], [station]))

    assert.match(pin.icon.html, /ers-station">Mu</)
    assert.match(pin.icon.html, />TLF</)
  })

  test("fits everything when places change, and only then", () => {
    const a = incident()
    const station = {lat: 47.01, lon: 8.01, name: "Musterdorf", short: "MD", teams: []}
    const hook = screen([a], [station])
    const map = lastMap()

    assert.equal(map.fits.length, 1)
    assert.deepEqual(map.fits[0].bounds.points.map((p) => p.lat), [47.0, 47.01])

    hook.handlers["screen:map"](data([{...a, teams: [unit("TLF")]}], [station]))
    assert.equal(map.fits.length, 1)
    assert.match(pins(hook).at(-1).icon.html, />TLF</)

    hook.handlers["screen:map"](data([a, incident({lat: 47.05})], [station]))
    assert.equal(map.fits.length, 2)
  })

  test("fits again when the screen changes its size", () => {
    screen([incident()])
    page.resize()

    assert.equal(lastMap().fits.length, 2)
  })

  test("an empty board shows the configured place", () => {
    screen([])

    assert.equal(lastMap().fits.length, 0)
    assert.deepEqual(lastMap().center, {lat: 47.0, lng: 8.0})
  })
})
