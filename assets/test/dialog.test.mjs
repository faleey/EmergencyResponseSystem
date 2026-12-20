import {beforeEach, describe, mock, test} from "node:test"
import assert from "node:assert/strict"
import {Dialog, openListFirst} from "../js/hooks.js"
import {browser, FakeElement, mount} from "./helpers.mjs"

let page, body, dialogs
beforeEach(() => {
  page = browser().document
  body = new FakeElement("body")
  dialogs = []
  page.body = body
  page.activeElement = body
  page.querySelectorAll = () => dialogs
  page.querySelector = () => dialogs[0] || null
})

// An element on the page behind the dialogs.
const onPage = (id) => Object.assign(new FakeElement("button"), {id, isConnected: true, closest: () => null})

const field = (overrides = {}) =>
  Object.assign(new FakeElement("input"), {tabIndex: 0, getClientRects: () => [{}], ...overrides})

const open = (fields) => {
  const el = new FakeElement("div")
  const panel = new FakeElement("div")
  el.querySelector = () => panel
  el.querySelectorAll = () => fields
  el.contains = (other) => other === panel || fields.includes(other)
  for (const f of [panel, ...fields]) f.closest = () => el
  dialogs.push(el)
  return {hook: mount(Dialog, el), panel}
}

// As LiveView does: the element goes, the browser's focus falls back to the body.
const close = (hook) => {
  dialogs = dialogs.filter((el) => el !== hook.el)
  if (hook.el.contains(page.activeElement)) page.activeElement = body
  hook.destroyed()
}

const tab = (shiftKey = false) => page.emit("keydown", page.activeElement, {key: "Tab", shiftKey})

describe("Dialog", () => {
  test("takes the focus, and gives it back to what opened it", () => {
    const button = onPage("new-incident")
    button.focus()

    const {hook, panel} = open([field()])
    assert.equal(page.activeElement, panel)

    close(hook)
    mock.timers.tick(1)
    assert.equal(page.activeElement, button)
  })

  test("finds the button again when the page has replaced it", () => {
    const button = onPage("edit-team-1")
    button.focus()
    const {hook} = open([field()])

    button.isConnected = false
    page.elements["edit-team-1"] = onPage("edit-team-1")
    close(hook)
    mock.timers.tick(1)
    assert.equal(page.activeElement, page.elements["edit-team-1"])
  })

  test("goes back to the first opener when one dialog has replaced another", () => {
    const settings = onPage("settings-button")
    settings.focus()
    const first = open([field()])
    close(first.hook)
    const second = open([field()])
    mock.timers.tick(1)
    assert.equal(page.activeElement, second.panel)

    close(second.hook)
    mock.timers.tick(1)
    assert.equal(page.activeElement, settings)
  })

  test("does not take the focus from where somebody has put it since", () => {
    onPage("settings-button").focus()
    const {hook} = open([field()])
    close(hook)
    const elsewhere = onPage("note-text")
    elsewhere.focus()
    mock.timers.tick(1)

    assert.equal(page.activeElement, elsewhere)
  })

  test("Tab stays in the dialog, both ways round", () => {
    const [first, middle, last] = [field(), field(), field()]
    const {panel} = open([first, middle, last])

    // From the panel and in the middle, the browser moves on.
    assert.equal(page.activeElement, panel)
    assert.equal(tab().prevented, false)
    middle.focus()
    assert.equal(tab().prevented, false)
    assert.equal(tab(true).prevented, false)

    last.focus()
    assert.equal(tab().prevented, true)
    assert.equal(page.activeElement, first)

    assert.equal(tab(true).prevented, true)
    assert.equal(page.activeElement, last)
  })

  test("skips what cannot be reached, and catches a lost focus", () => {
    const [hidden, disabled, first, last] = [field({getClientRects: () => []}), field({disabled: true}), field(), field()]
    open([hidden, disabled, first, last, field({tabIndex: -1})])

    last.focus()
    tab()
    assert.equal(page.activeElement, first)

    page.activeElement = body
    assert.equal(tab().prevented, true)
    assert.equal(page.activeElement, first)
  })

  test("only the dialog on top holds the keyboard, and none after closing", () => {
    const [below, above] = [field(), field()]
    const one = open([below])
    const two = open([above])
    above.focus()
    tab()
    assert.equal(page.activeElement, above)

    close(two.hook)
    close(one.hook)
    page.activeElement = body
    assert.equal(tab().prevented, false)
  })
})

describe("openListFirst", () => {
  const press = (key, fields = {}, dataset = {instant: ""}) => {
    const select = Object.assign(new FakeElement("select", dataset), {opened: 0, showPicker: () => select.opened++})
    select.closest = () => ("instant" in dataset ? select : null)
    const event = {key, target: select, prevented: false, preventDefault: () => (event.prevented = true), ...fields}
    openListFirst(event)
    return [select.opened, event.prevented]
  }

  test("keys that would choose at once open the list", () => {
    for (const key of ["ArrowDown", "ArrowUp", "Home", "t"]) assert.deepEqual(press(key), [1, true], key)
  })

  test("other keys, shortcuts and other selects are left alone", () => {
    assert.deepEqual(press("Tab"), [0, false])
    assert.deepEqual(press("Enter"), [0, false])
    assert.deepEqual(press("r", {metaKey: true}), [0, false])
    assert.deepEqual(press("ArrowDown", {}, {}), [0, false])
  })

  test("a browser that cannot open it keeps its own behaviour", () => {
    const select = new FakeElement("select", {instant: ""})
    select.closest = () => select
    const event = {key: "ArrowDown", target: select, preventDefault: () => assert.fail()}
    openListFirst(event)
  })
})
