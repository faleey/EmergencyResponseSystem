// Loaded before the tests (`node --import`): lets Node run assets/js/hooks.js as it is.
// The hooks import Leaflet, which needs a browser, so they get ./fake_leaflet.mjs instead,
// and hooks.js is an ES module although nothing tells Node so (esbuild does not need it).
import {registerHooks} from "node:module"

const fakeLeaflet = new URL("./fake_leaflet.mjs", import.meta.url).href

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "../vendor/leaflet") return {url: fakeLeaflet, shortCircuit: true}
    const resolved = nextResolve(specifier, context)
    return resolved.url.includes("/assets/js/") ? {...resolved, format: "module"} : resolved
  },
})
