// Separately compiled sub-apps streamed and mounted inside named DOM slots.
// Each sub-app runs in its own WebAssembly instance and linear memory, so
// unmounting frees its memory and a crash stays contained to that slot.
//
// Sections as in media.js: an app's runtime.js holds the ones its wasm uses.

const HEX = '0123456789abcdef';

function bytesToHex(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    const b = bytes[i];
    out += HEX[b >> 4] + HEX[b & 0xf];
  }
  return out;
}

function subAppState(host) {
  return host.own('joy/subapp', () => {
    const state = {
      slots: new Map(), // slot -> { app, slotEl, protocol, url, deliverInbound }
      listeners: new Map(), // slot -> Set<emit>
      generations: new Map(), // slot -> number
    };
    host.onUnmount(() => {
      for (const slot of [...state.slots.keys()]) teardownSlot(state, host, slot, false);
      state.listeners.clear();
      state.generations.clear();
    });
    return state;
  });
}

function emitSlot(state, slot, writer) {
  const subs = state.listeners.get(slot);
  if (!subs || subs.size === 0) return;
  const bytes = writer.done();
  for (const emit of [...subs]) emit(bytes);
}

function teardownSlot(state, host, slot, notify) {
  const entry = state.slots.get(slot);
  if (!entry) return;
  state.slots.delete(slot);
  host.onNodeLeave?.(entry.slotEl, null);
  try { entry.app.unmount(); } catch {}
  try { host.dom.clear(entry.slotEl); } catch {}
  if (notify) emitSlot(state, slot, new WireWriter().u8(4));
}

//// effect joy/subapp/prefetch
defineEffect('joy/subapp/prefetch', (args, host) => {
  const url = args.str();
  host.prefetchModule(url).catch(() => {});
});

//// effect joy/subapp/mount
defineEffect('joy/subapp/mount', async (args, host) => {
  const slot = args.str();
  const url = args.str();
  const protocol = args.str();
  const bootBytes = args.bytes();
  const state = subAppState(host);
  const gen = (state.generations.get(slot) ?? 0) + 1;
  state.generations.set(slot, gen);
  const isStale = () => !!host.signal?.aborted || host.unmountSignal.aborted || state.generations.get(slot) !== gen;

  const slotEl = host.element('[data-joy-slot="' + slot + '"]');
  if (!slotEl) return new WireWriter().u8(1).str(slot);

  teardownSlot(state, host, slot, false);

  let mod;
  try {
    mod = await host.compileModule(url);
  } catch (err) {
    if (isStale()) return NO_REPLY;
    const tag = err?.name === 'CompileError' ? 3 : 2;
    return new WireWriter().u8(tag).str(err?.message ?? String(err));
  }
  if (isStale()) return NO_REPLY;

  let ready = false;
  let rejected = null;
  let deliverInbound = null;
  let entry = null;
  const queuedOut = [];

  const childEffects = new Map();
  const childSubscriptions = new Map();

  childEffects.set('joy/subapp/child_ready', (a) => {
    a.str();
    ready = true;
  });
  childEffects.set('joy/subapp/child_rejected', (a) => {
    const kind = a.str();
    if (kind === 'protocol_mismatch') rejected = { kind, expected: a.str(), found: a.str() };
    else rejected = { kind, reason: a.str() };
  });
  childEffects.set('joy/subapp/child_out', (a) => {
    const payload = a.bytes();
    if (!entry) queuedOut.push(payload);
    else emitSlot(state, slot, new WireWriter().u8(1).bytes(payload));
  });
  childEffects.set('joy/subapp/child_protocol_error', (a) => {
    const reason = a.str();
    emitSlot(state, slot, new WireWriter().u8(2).str(reason));
  });
  childSubscriptions.set('joy/subapp/child_in', (_a, _h, emit) => {
    deliverInbound = (bytes) => emit(new WireWriter().bytes(bytes));
    return () => { deliverInbound = null; };
  });

  let childApp;
  try {
    childApp = await host.mountChild({
      wasm: mod,
      root: slotEl,
      flags: protocol + '\n' + bytesToHex(bootBytes),
      effects: childEffects,
      subscriptions: childSubscriptions,
      onCrash: (err) => {
        if (state.slots.get(slot)?.app === childApp) {
          teardownSlot(state, host, slot, false);
          emitSlot(state, slot, new WireWriter().u8(3).str(err?.message ?? String(err)));
        }
      },
    });
  } catch (err) {
    try { host.dom.clear(slotEl); } catch {}
    if (isStale()) return NO_REPLY;
    return new WireWriter().u8(6).str(err?.message ?? String(err));
  }

  if (rejected) {
    try { childApp.unmount(); } catch {}
    try { host.dom.clear(slotEl); } catch {}
    if (isStale()) return NO_REPLY;
    if (rejected.kind === 'protocol_mismatch') {
      return new WireWriter().u8(4).str(rejected.expected).str(rejected.found);
    }
    return new WireWriter().u8(5).str(rejected.reason);
  }

  if (!ready) {
    try { childApp.unmount(); } catch {}
    try { host.dom.clear(slotEl); } catch {}
    if (isStale()) return NO_REPLY;
    return new WireWriter().u8(5).str('module did not signal sub-app readiness');
  }

  if (isStale()) {
    try { childApp.unmount(); } catch {}
    try { host.dom.clear(slotEl); } catch {}
    return NO_REPLY;
  }

  entry = {
    app: childApp,
    slotEl,
    protocol,
    url,
    deliverInbound: (bytes) => { deliverInbound?.(bytes); },
  };
  state.slots.set(slot, entry);
  host.onNodeLeave?.(slotEl, () => {
    if (state.slots.get(slot) === entry) teardownSlot(state, host, slot, true);
  });

  if (queuedOut.length > 0) {
    const initial = queuedOut.splice(0);
    queueMicrotask(() => {
      if (state.slots.get(slot) !== entry) return;
      for (const payload of initial) emitSlot(state, slot, new WireWriter().u8(1).bytes(payload));
    });
  }

  return new WireWriter().u8(0);
});

//// effect joy/subapp/send
defineEffect('joy/subapp/send', (args, host) => {
  const slot = args.str();
  const payload = args.bytes();
  const state = subAppState(host);
  const entry = state.slots.get(slot);
  if (entry) entry.deliverInbound(payload);
});

//// effect joy/subapp/unmount
defineEffect('joy/subapp/unmount', (args, host) => {
  const slot = args.str();
  const state = subAppState(host);
  state.generations.set(slot, (state.generations.get(slot) ?? 0) + 1);
  teardownSlot(state, host, slot, true);
});

//// subscription joy/subapp/listen
defineSubscription('joy/subapp/listen', (args, host, emit) => {
  const slot = args.str();
  const state = subAppState(host);
  let set = state.listeners.get(slot);
  if (!set) state.listeners.set(slot, set = new Set());
  set.add(emit);
  return () => {
    set.delete(emit);
    if (set.size === 0) state.listeners.delete(slot);
  };
});
