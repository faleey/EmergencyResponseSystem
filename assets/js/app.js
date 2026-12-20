// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/emergency_response"
import topbar from "../vendor/topbar"
import {OpsMap, LocationPicker, JobMap, ScreenMap, BigScreen, AutoPage, Clock, Push, endPush, Dialog, openListFirst} from "./hooks"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  // A function, so a reconnect sends the name entered in the meantime.
  params: () => ({
    _csrf_token: csrfToken,
    user_name: localStorage.getItem("ers:user") || "",
    member_token: localStorage.getItem("ers:member") || "",
    compact: localStorage.getItem("ers:compact") === "1",
    tz_offset: -new Date().getTimezoneOffset(),
  }),
  hooks: {...colocatedHooks, OpsMap, LocationPicker, JobMap, ScreenMap, BigScreen, AutoPage, Clock, Push, Dialog},
})

// Remember the name of the person using this device (set via the name dialog).
window.addEventListener("phx:store-name", (e) => localStorage.setItem("ers:user", e.detail.name))

// Remember whether this device shows the incidents as a compact list.
window.addEventListener("phx:store-compact", (e) => localStorage.setItem("ers:compact", e.detail.compact ? "1" : "0"))

// Remember on a personal phone who checked in with the QR code ("" forgets).
// A phone that no longer belongs to anybody gets no notifications either.
window.addEventListener("phx:store-member", (e) => {
  localStorage.setItem("ers:member", e.detail.token)
  if (e.detail.token === "") endPush()
})

// Copies an element's text. The clipboard API only exists on https/localhost,
// so fall back to selecting it on plain http in the local network.
window.addEventListener("ers:copy", async (e) => {
  const text = e.target.textContent
  let ok = true
  try {
    await navigator.clipboard.writeText(text)
  } catch (_) {
    const area = document.createElement("textarea")
    area.value = text
    document.body.append(area)
    area.select()
    ok = document.execCommand("copy")
    area.remove()
  }
  const button = document.getElementById("copy-report")
  if (!ok || !button || button.dataset.busy) return
  const before = button.innerHTML
  button.dataset.busy = "1"
  button.textContent = button.dataset.done
  setTimeout(() => {
    button.innerHTML = before
    delete button.dataset.busy
  }, 1500)
})

window.addEventListener("ers:print", () => window.print())

// The same for pages without LiveView.
document.addEventListener("click", (e) => {
  if (e.target.closest?.("[data-print]")) window.print()
})

document.addEventListener("keydown", openListFirst)

// Enter in an input with data-enter-click clicks the given button instead of
// submitting the surrounding form (used for the address search).
document.addEventListener("keydown", (e) => {
  const target = e.target.closest?.("[data-enter-click]")
  if (e.key === "Enter" && target) {
    e.preventDefault()
    document.getElementById(target.dataset.enterClick)?.click()
  }
})

// Short acoustic signal when someone else reports a new incident.
// Browsers only allow audio after the first interaction with the page.
let audio
window.addEventListener("phx:alert", (e) => {
  if (e.detail.priority === 1) navigator.vibrate?.([300, 150, 300])
  try {
    audio ||= new (window.AudioContext || window.webkitAudioContext)()
    const beeps = e.detail.priority === 1 ? 3 : 1
    for (let i = 0; i < beeps; i++) {
      const osc = audio.createOscillator()
      const gain = audio.createGain()
      const start = audio.currentTime + i * 0.25
      osc.frequency.value = 880
      gain.gain.setValueAtTime(0.15, start)
      gain.gain.exponentialRampToValueAtTime(0.001, start + 0.18)
      osc.connect(gain).connect(audio.destination)
      osc.start(start)
      osc.stop(start + 0.2)
    }
  } catch (_) {
    // Audio is a nice-to-have.
  }
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#dc2626"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

