import {describe, mock, test} from "node:test"
import assert from "node:assert/strict"
import {AutoPage, BigScreen, Clock} from "../js/hooks.js"
import {browser, FakeElement, mount} from "./helpers.mjs"

describe("BigScreen", () => {
  const wakeLock = () => {
    const lock = {requests: [], released: 0, release: () => lock.released++}
    lock.request = (kind) => {
      lock.requests.push(kind)
      return Promise.resolve(lock)
    }
    return lock
  }

  test("the button switches full screen on and off", () => {
    const {document} = browser()
    let entered = 0
    document.documentElement.requestFullscreen = () => (entered++, Promise.resolve())
    const hook = mount(BigScreen)
    const button = new FakeElement("button", {fullscreen: ""})

    hook.el.emit("click", new FakeElement("div"))
    assert.equal(entered, 0)

    hook.el.emit("click", button)
    assert.equal(entered, 1)

    document.fullscreenElement = document.documentElement
    hook.el.emit("click", button)
    assert.deepEqual([entered, document.fullscreenExits], [1, 1])
  })

  test("a browser without full screen does not break the button", () => {
    browser()
    const hook = mount(BigScreen)

    hook.el.emit("click", new FakeElement("button", {fullscreen: ""}))
  })

  test("keeps the display awake, again after the page was hidden", async () => {
    const lock = wakeLock()
    const {document} = browser({wakeLock: lock})
    const hook = mount(BigScreen)
    await Promise.resolve()

    assert.deepEqual(lock.requests, ["screen"])

    document.visibilityState = "hidden"
    document.emit("visibilitychange")
    assert.equal(lock.requests.length, 1)

    document.visibilityState = "visible"
    document.emit("visibilitychange")
    assert.equal(lock.requests.length, 2)

    hook.destroyed()
    assert.equal(lock.released, 1)
    document.emit("visibilitychange")
    assert.equal(lock.requests.length, 2)
  })

  test("works where the browser has no wake lock or refuses it", async () => {
    browser()
    mount(BigScreen).destroyed()

    browser({wakeLock: {request: () => Promise.reject(new Error("not allowed"))}})
    const hook = mount(BigScreen)
    await Promise.resolve()
    hook.destroyed()
  })
})

describe("AutoPage", () => {
  const list = (sizes) => {
    browser()
    const el = Object.assign(new FakeElement("ul"), {scrollTop: 0, clientHeight: 1000, scrollHeight: 2500, scrolls: [], ...sizes})
    el.scrollTo = (to) => el.scrolls.push(to)
    return mount(AutoPage, el)
  }

  test("moves on by most of a page every ten seconds", () => {
    const {el} = list()

    mock.timers.tick(9999)
    assert.deepEqual(el.scrolls, [])

    mock.timers.tick(1)
    assert.deepEqual(el.scrolls, [{top: 850, behavior: "smooth"}])

    el.scrollTop = 850
    mock.timers.tick(10000)
    assert.equal(el.scrolls.at(-1).top, 1700)
  })

  test("starts again at the top after the end", () => {
    const {el} = list({scrollTop: 1499})

    mock.timers.tick(10000)
    assert.equal(el.scrolls.at(-1).top, 0)
  })

  test("leaves a list alone that fits", () => {
    const {el} = list({scrollHeight: 1001})

    mock.timers.tick(60000)
    assert.deepEqual(el.scrolls, [])
  })

  test("waits a minute after somebody scrolled by hand", () => {
    for (const type of ["wheel", "pointerdown", "touchstart"]) {
      const {el} = list()
      mock.timers.tick(5000)
      el.emit(type)

      // In small steps: within one tick the mocked clock already shows the tick's end.
      for (let i = 0; i < 12; i++) mock.timers.tick(5000)
      assert.deepEqual(el.scrolls, [], type)

      mock.timers.tick(5000)
      assert.equal(el.scrolls.length, 1, type)
    }
  })

  test("stops when the page goes", () => {
    const hook = list()
    hook.destroyed()

    mock.timers.tick(30000)
    assert.deepEqual(hook.el.scrolls, [])
  })
})

describe("Clock", () => {
  test("shows the time with seconds and keeps it going", () => {
    browser()
    const hook = mount(Clock)

    assert.match(hook.el.textContent, /^\d\d:\d\d:00$/)

    mock.timers.tick(1000)
    assert.match(hook.el.textContent, /^\d\d:\d\d:01$/)

    hook.destroyed()
    mock.timers.tick(5000)
    assert.match(hook.el.textContent, /:01$/)
  })
})
