# Proposal: separately compiled sub-apps for Joy

31 Dec 2026

Joy should be able to split a large web application into a small shell and separately compiled sub-apps that stream on demand. Each sub-app is its own Roc entrypoint targeting a companion `subapp` platform and compiling to its own `.wasm` module. The shell and sub-apps share typed contracts through a pure Roc package at build time and exchange binary `Wire` messages through Joy's runtime at run time.

Single-module Joy apps stay as they are. Keep composing pages inside one app when the whole application fits comfortably in your initial load budget — one `Model`, one `Msg`, and direct `Html.map`/`Effect.map` composition remain simpler. Reach for separately compiled sub-apps when cold-load WASM size matters, when rare or heavy sections (editors, admin consoles, reporting tools, importers) shouldn't slow down first paint, or when independent teams want faster incremental builds.

A working spike in this branch builds a shell and three sub-app `.wasm` modules on Roc 0.1.0, streams them over HTTP with `WebAssembly.compileStreaming`, and verifies typed messaging, prefetch caching, crash isolation, and protocol-mismatch rejection end to end.

## How the parts fit

A split application has one shell entrypoint, one or more sub-app entrypoints, and a shared pure-Roc API package. Sub-apps never import each other, and the shell never imports a sub-app's implementation or views.

```text
packages / modules:
  api/            shared Boot, Inbound, Outbound types + Wire codecs (no platform)
  notes/          feature rules & views (no platform)
  calculator/     feature rules & views (no platform)

entrypoints:
  shell/app.roc       platform: joy/platform   -> shell.wasm      (boots first)
  notes/app.roc       platform: joy/subapp     -> notes.wasm      (streamed on demand)
  calculator/app.roc  platform: joy/subapp     -> calculator.wasm (streamed on demand)

shared browser runtime:
  runtime.js          built once by JoyRuntime.generate_all across all .wasm files
```

| Name | What it is | Platform | How many |
| --- | --- | --- | --- |
| Shell app | Owns navigation, URL history, top-level chrome, session state, and named slots. | `platform/main.roc` | One |
| Sub-app entrypoint | Thin adapter wiring a pure feature package into a slot contract. | `subapp/main.roc` | One per split module |
| Shared API package | Declares `protocol`, `Boot`, `Inbound`, `Outbound`, and their `Wire` codecs. | None (pure package) | One per contract |
| Joy runtime | Stream-compiles `.wasm` modules, caches `WebAssembly.Module`, owns slot lifecycle and message relay. | `www/runtime.js` + `www/features/subapp.js` | One shared file |

## Structure of a sub-app

### The companion `subapp` platform

A sub-app compiles against Joy's companion `subapp` platform (`subapp/main.roc`). It links the exact same compiled Rust host (`host.wasm`) as full Joy — zero duplicate host code — but narrows the exposed API and replaces the root `Str` flags contract with typed boundary types:

```roc
platform ""
	requires {
		[Model : model, Msg : msg, Boot : boot, Inbound : inbound, Outbound : outbound] for
			init : boot -> (model, List(Effect(msg)), List(outbound)),
		protocol : Str,
		decode_boot : List(U8) -> Try(Boot, Str),
		decode_inbound : List(U8) -> Try(Inbound, Str),
		encode_outbound : Outbound -> List(U8),
		update : Model, Msg -> (Model, List(Effect(Msg)), List(Outbound)),
		on_inbound : Model, Inbound -> (Model, List(Effect(Msg)), List(Outbound)),
		view : Model -> Html(Msg),
		subscriptions : Model -> List(Sub(Msg))
	}
	exposes [Effect, Sub, Wire, Http, Time, Keyboard, Console, DOM, Clipboard, WebCrypto, Media, Lazy]
```

Three design choices fall out of that header:

1. **Standard Joy effects stay untouched.** `Effect(Msg)` and `Sub(Msg)` are identical to full Joy, so `Http`, `Time`, `DOM`, `Keyboard`, `Clipboard`, `WebCrypto`, and `Media` work inside a sub-app without wrappers. Outbound messages return alongside effects as `List(Outbound)`, so a sub-app cannot emit an untyped host message.
2. **Page-global capabilities are omitted at compile time.** `Navigation`, `Port`, and `SubApp` are not exposed by `subapp`. A sub-app that tries to `import pf.Navigation` fails to compile (`package module is private`), ensuring one owner for browser history and document-level navigation.
3. **Zero host-ABI churn.** `subapp/main.roc` wraps `Model` in `SubModel : [Running(Model), Rejected]` and `Msg` in `SubMsg : [Child(Msg), HostInbound(List(U8)), InboundWireError(Str)]`, then provides the standard `roc_init`/`roc_update`/`roc_render`/`roc_subs` symbols to the existing `host.wasm`.

### Pure feature package + thin entrypoint

Like a well-structured single-module Joy app, the feature's logic and views live in a pure Roc package (`notes/Notes.roc`) with no platform dependency, so unit tests run directly with `roc test`. The sub-app entrypoint (`notes/app.roc`) only connects the feature to the shared contract:

```roc
app [protocol, decode_boot, decode_inbound, encode_outbound, init, update, on_inbound, view, subscriptions] {
	api: "../api/main.roc",
	html: "https://github.com/lukewilliamboswell/joy-html/...",
	notes: "main.roc",
	pf: platform "../../../subapp/main.roc",
}

import api.Protocol
import notes.Notes

protocol = Protocol.version
decode_boot = Protocol.decode_boot
decode_inbound = Protocol.decode_inbound
encode_outbound = Protocol.encode_outbound

init = |boot| { (model, out) = Notes.init(boot); (model, [], out) }
update = |model, msg| { (next, out) = Notes.update(model, msg); (next, [], out) }
on_inbound = |model, inbound| { (next, out) = Notes.on_inbound(model, inbound); (next, [], out) }
view = Notes.view
subscriptions = |_| []
```

## Streaming, slots, and shell coordination

Full Joy exposes `platform/SubApp.roc`, backed by a tree-shaken feature file (`www/features/subapp.js`). Apps that never import `SubApp` pay zero bytes in `runtime.js`.

### Named DOM slots

The shell renders an empty container element in its view:

```roc
SubApp.slot("workspace", [Attribute.attribute("data-testid", "workspace-slot")])
```

This emits `<div data-joy-slot="workspace" ...></div>` with zero virtual children. Because Joy's patcher only mutates nodes whose virtual representation changed, re-rendering the shell never touches the child's DOM inside that container. If the shell later removes the slot element from its view without calling `SubApp.unmount`, Joy's `cleanupSubtree` triggers an `onNodeLeave` hook that unmounts the orphaned sub-app automatically.

### Streaming, prefetch, and avoiding waterfalls

- **`SubApp.prefetch(url)`** starts `fetch(url)` and `WebAssembly.compileStreaming(res)` (falling back to `WebAssembly.compile(await res.arrayBuffer())` if the host omits `Content-Type: application/wasm`) and caches the resulting `Promise<WebAssembly.Module>` by URL. Failed promises are evicted so later attempts can retry.
- **`SubApp.mount({ slot, url, protocol, boot, on_result })`** reuses the cached `WebAssembly.Module` if prefetched, or streams and compiles it on first visit. The effect is automatically keyed by `"joy/subapp/mount/${slot}"` via `Effect.with_key`: navigating away while a module is still downloading aborts the stale mount and discards its reply.
- **No request waterfalls.** Because `SubApp.mount` is an ordinary `Effect`, the shell can return `[SubApp.mount(...), Http.get(...)]` in the same `update` step so the `.wasm` download and the route's data fetch run concurrently, then pass the data in via `SubApp.send`.
- **`SubApp.send({ slot, bytes })`** delivers raw binary frames into the mounted child's `on_inbound`.
- **`SubApp.unmount(slot)`** cancels the child's active subscriptions, clears the slot DOM, drops the `WebAssembly.Instance`, and notifies listeners with `Unmounted`.
- **`SubApp.listen({ slot, decode, on_event })`** subscribes to typed outbound messages and slot lifecycle events:

```roc
Event(out, err) : [
	Message(Try(out, err)),
	ProtocolError(Str),
	Crashed(Str),
	Unmounted,
	WireError(Wire.Problem),
]
```

## Type safety and isolation across the boundary

### Two layers of safety: compile time and rolling deploys

1. **Compile time.** Both the shell and the sub-app import the same pure-Roc `api` package (`Boot`, `Inbound`, `Outbound`, and their `Wire` codecs). Changing a field or tag breaks compilation of any mismatched shell or sub-app before deployment.
2. **Runtime handshake (deploy skew).** During a rolling deploy, a browser running shell v1 may request a sub-app rebuilt for v2. `SubApp.mount` passes `protocol` and the hex-encoded `boot` bytes in `flags` (`"<protocol>\n<hex>"`). Inside `subapp/main.roc`'s `init_for_host`, the child compares `incoming_protocol != protocol` **synchronously on step 0 before `init` runs**. On mismatch it emits `joy/subapp/child_rejected` with both strings, the runtime immediately unmounts the instance and clears the slot, and the shell receives `Err(ProtocolMismatch({ expected, found }))` so it can prompt a clean reload.

### Why separate linear memories beat shared memory in the browser

Native plugin systems often share one heap across dynamic libraries so values cross without encoding, at the cost of keeping every library loaded until process exit (because strings can point into static data segments) and letting any plugin crash bring down the host.

On WebAssembly in the browser, keeping each sub-app in its own linear memory and passing binary `Wire` bytes is a deliberate advantage:

- **Safe unloading.** Unmounting a sub-app drops its `WebAssembly.Instance` and linear memory immediately while keeping the compiled `WebAssembly.Module` cached for fast remounts.
- **Fault containment.** If a sub-app traps (`crash`, out-of-bounds, stack overflow), Joy's per-mount `onCrash` hook catches the `WebAssembly.RuntimeError`, tears down the slot, and delivers `Crashed(reason)` to the shell. The shell stays alive and can display recovery UI or mount another sub-app.
- **Zero ABI layout coupling.** Tag ordering changes between compiler versions cannot silently reinterpret memory across modules; every frame is validated by `Wire` tags and explicit decoders.
- **Fast enough for UI events.** In the spike, a full `Ping` → `Pong` round-trip (shell click → `Wire` encode → JS relay → child `on_inbound` → `Wire` encode → JS relay → shell DOM update) took **~199 µs**.

## What the Joy runtime takes on

| Responsibility | Rule in `www/runtime.js` and `www/features/subapp.js` |
| --- | --- |
| Per-mount isolation | `mount()` accepts optional `effects`, `subscriptions`, `onCrash`, and `loadModule` maps. Child mounts resolve effects in order: child-local (`joy/subapp/child_*`) → parent-local overrides → global `definedEffects`. |
| Event safety | Joy's `EVENTS`, `LIVE`, and `TAKEN` symbols are already scoped per `makeRuntime` instance, so a parent runtime can never dispatch a child's `handler_id` into the parent's WASM memory. |
| Orphan cleanup | `host.onNodeLeave(slotEl, fn)` hooks into `cleanupSubtree` so removing a slot node from the parent view unmounts its sub-app automatically. |
| Module caching | `compileModule(url)` caches `Promise<WebAssembly.Module>` per URL, uses `WebAssembly.compileStreaming` when `application/wasm` is served, and evicts rejected promises. |
| Shared runtime JS | `JoyRuntime.generate_all` scans the shell and all sub-app `.wasm` files together and outputs one tree-shaken `runtime.js` containing the union of features any module uses. |
| Test DOM invariants | `tests/fakedom.mjs` supports `[attr="val"]` selectors scoped to `within` and stops `checkNodes` at `data-joy-slot` boundaries (each mounted child runs its own `checkNodes`). |

## Testing

Each layer stays fast and independently verifiable:

| Level | What runs | What it catches |
| --- | --- | --- |
| Package `expect`s | `roc test` on `api` and each feature package | Codec drift, pure state-machine regressions |
| Platform `expect`s | `roc test platform/SubApp.roc` and `JoyRuntime.roc` | Mount/event wire framing, keyed cancellation, runtime tree-shaking |
| Multi-WASM harness | `node examples/subapps/test.mjs` on fake DOM + local HTTP server | Prefetch hit counts, slot DOM isolation, inbound/outbound relay, crash containment, `ProtocolMismatch`, HTTP `WebAssembly.compileStreaming` + cache reuse |
| Compile-time negative controls | `roc check` importing `pf.Navigation` from a `subapp` entrypoint | Accidental page-global capability leakage |

## Evidence from the spike

All measurements below were run on Apple silicon with Roc 0.1.0 (`--opt=size --target=wasm32 --wasm-stack-size=1048576`), `rustc 1.94.0`, and Node `v26.15.1` on `examples/subapps/`:

### Module sizes and build times

| Artifact | Build time | Raw | `gzip -9` | `brotli -q 11` |
| --- | ---: | ---: | ---: | ---: |
| `shell.wasm` | 1.5 s | 132,272 B | 56,942 B | 48,772 B |
| `notes.wasm` | 1.2 s | 113,273 B | 42,706 B | 35,786 B |
| `calculator.wasm` | 1.2 s | 110,385 B | 41,293 B | 34,495 B |
| `stale.wasm` (v0 negative control) | 1.0 s | 102,766 B | 38,025 B | 31,881 B |
| Shared `runtime.generated.mjs` (tree-shaken) | — | 70,993 B | ~20 KB | ~18 KB |

### Runtime timings

| Operation | Measured result |
| --- | ---: |
| Cold `WebAssembly.compile(notes.wasm)` | **3.76 ms** |
| Cached unmount + remount (including initial DOM render and ready handshake) | **1.70 ms** (median over 20 cycles) |
| Shell ↔ sub-app `Ping` → `Pong` round-trip (500 consecutive dispatches) | **198.9 µs / round-trip** (99.5 ms total, 500/500 delivered) |

### Verified behaviors

- Shell boots with zero sub-app fetches; `SubApp.prefetch` downloads and compiles `notes.wasm` once without mounting DOM; `SubApp.mount` reuses the cached module.
- Child input/click events update child DOM and emit typed `StatusChanged` messages to the shell; shell re-renders leave child DOM untouched and pass `fakedom.mjs` `checkNodes` on both runtimes.
- Shell sends typed `SetTheme(Dark)` and `Ping(1)` inbound messages to `notes.wasm`; child reacts in place.
- Clicking "Simulate crash" (`crash "simulated sub-app fault"`) inside `calculator.wasm` traps the child, clears its slot, notifies the shell with `Crashed(...)`, and leaves the shell healthy to mount `notes.wasm` immediately afterward.
- Mounting `stale.wasm` (`protocol = "subapps-demo-v0"`) against shell (`"subapps-demo-v1"`) fails before `init` with `Err(ProtocolMismatch({ expected: "subapps-demo-v0", found: "subapps-demo-v1" }))` and leaves the slot empty.
- Unmounting the shell tears down the mounted sub-app and clears its slot.
- Local HTTP test serving `Content-Type: application/wasm` confirms `WebAssembly.compileStreaming` mounts `notes.wasm` in one HTTP request and serves subsequent remounts from cache with zero additional HTTP requests.
- Attempting `import pf.Navigation` inside a `subapp` entrypoint fails `roc check` with `package module is private`.

### Compiler constraints noted on Roc 0.1.0

- **No cross-package symlinks.** Roc 0.1.0 rejects symlinks resolving outside a package root (`import outside package`). Shared pure packages such as `wire/` must live in their own package directory (like `joy-html`), and `subapp/` needs real module files rather than symlinks to `platform/`.
- **Rigid platform types in `requires`.** Declaring `[Model : model, Msg : msg, Boot : boot, Inbound : inbound, Outbound : outbound] for init : ...` introduces the capitalized rigid names `Model`, `Msg`, `Boot`, `Inbound`, `Outbound` for all subsequent `requires` declarations in `subapp/main.roc`.

## Costs, trade-offs, and open questions

- **Duplication across chunks.** Each `.wasm` statically links the pure Roc libraries it reaches (JSON/Wire parsers, formatting tables, shared domain types). Splitting on **coarse boundaries** (e.g., light shell vs heavy feature areas, or auth/onboarding vs main workspace) yields large initial-load reductions; splitting every small screen into its own `.wasm` will increase total bytes downloaded across a full session.
- **Keep `wire` as a standalone package.** Just as `joy-html` was extracted so platforms, apps, and pure packages share one nominal `Html` type, publishing `joy-wire` as a small standalone package lets shared API packages import `Wire` cleanly without depending on a platform.
- **Preserving `Lazy` inside `subapp`.** The spike currently wraps the child's root view with `Html.map(view(model), |m| Child(m))` in `subapp/main.roc`. Switching to a top-level `Lazy.map` binding (or verifying `Html.lazy` stability across the root wrapper) should be benchmarked before stabilizing `subapp`.
- **Single-source module maintenance between `platform/` and `subapp/`.** In the spike, shared platform modules (`Effect.roc`, `Sub.roc`, `Http.roc`, etc.) were copied into `subapp/`. Before shipping, a small generator or shared internal package should keep them guaranteed identical in CI.
- **CLI and bundling ergonomics.** `./joy build` and `./joy dev` currently assume one app entrypoint per bundle (though `JoyRuntime.generate_all` already supports multiple `.wasm` files). Adding a multi-entrypoint manifest to `./joy build` (with content-hashed URLs and per-chunk size budgets) and hot-reload support for mounted sub-apps are the natural next steps.
- **Hydration inside slots.** The spike covers client-side streaming mounts into empty slots. Supporting SSR HTML inside a slot that a lazily streamed sub-app hydrates on demand is straightforward in principle (`mountChild({ hydrate: true })`), but needs explicit handling of user interactions before the chunk arrives.
