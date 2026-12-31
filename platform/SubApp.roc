## Stream, mount and communicate with separately compiled sub-apps.
##
## A shell app renders a named [SubApp.slot] in its view, streams a compiled
## sub-app `.wasm` into that slot with [SubApp.mount], sends typed messages
## with [SubApp.send], and listens for outbound messages and lifecycle events
## with [SubApp.listen].
##
## Each sub-app compiles against Joy's companion `subapp` platform and runs in
## its own WebAssembly instance and linear memory. Unmounting frees its memory,
## and a crash in a sub-app is contained to its slot and reported to the shell.
import html.Attribute
import html.Html
import Effect
import Sub
import Wire

SubApp := [].{

	## Why mounting a sub-app failed.
	MountError : [
		MissingSlot(Str),
		FetchFailed(Str),
		CompileFailed(Str),
		ProtocolMismatch({ expected : Str, found : Str }),
		BootDecodeFailed(Str),
		Crashed(Str),
		EffectFailed({ name : Str, message : Str }),
		WireError(Wire.Problem),
	]

	## An event emitted by a mounted sub-app slot.
	Event(out, err) : [
		Message(Try(out, err)),
		ProtocolError(Str),
		Crashed(Str),
		Unmounted,
		WireError(Wire.Problem),
	]

	## Render an empty host element where a sub-app can mount. The shell must
	## keep this container childless so its view diff leaves the sub-app's DOM
	## untouched.
	slot : Str, List(Attribute(msg)) -> Html(msg)
	slot = |name, attrs| Html.div([Attribute.attribute("data-joy-slot", name)].concat(attrs), [])

	## Start streaming and compiling a sub-app module ahead of time so a later
	## [SubApp.mount] for the same URL instantiates immediately from cache.
	prefetch : Str -> Effect(msg)
	prefetch = |url| Effect.send("joy/subapp/prefetch", Wire.writer({}).str(url).done())

	## Stream, compile, verify and mount a sub-app into `slot`.
	##
	## Keyed by `slot`: starting a second mount for the same slot aborts any
	## in-flight download and ignores its stale reply.
	mount : { slot : Str, url : Str, protocol : Str, boot : List(U8), on_result : Try({}, MountError) -> msg } -> Effect(msg)
	mount = |{ slot: target, url, protocol, boot, on_result }|
		Effect.call(
			"joy/subapp/mount",
			Wire.writer({}).str(target).str(url).str(protocol).bytes(boot).done(),
			|reply| on_result(decode_mount_reply(reply)),
		).with_key("joy/subapp/mount/${target}")

	## Send encoded inbound bytes to the sub-app mounted in `slot`.
	send : { slot : Str, bytes : List(U8) } -> Effect(msg)
	send = |{ slot: target, bytes }| Effect.send("joy/subapp/send", Wire.writer({}).str(target).bytes(bytes).done())

	## Unmount the sub-app in `slot`, cancel its subscriptions, clear its DOM
	## container, and release its WebAssembly instance.
	unmount : Str -> Effect(msg)
	unmount = |target| Effect.send("joy/subapp/unmount", Wire.writer({}).str(target).done())

	## Subscribe to outbound messages and lifecycle events from `slot`.
	listen : { slot : Str, decode : List(U8) -> Try(out, err), on_event : Event(out, err) -> msg } -> Sub(msg)
	listen = |{ slot: target, decode, on_event }|
		Sub.listen(
			"joy/subapp/listen",
			Wire.writer({}).str(target).done(),
			|bytes| on_event(decode_slot_event(bytes, decode)),
		)
}

decode_mount_reply : List(U8) -> Try({}, SubApp.MountError)
decode_mount_reply = |raw| {
	answer = Effect.reply(raw) ? |EffectFailed(err)| EffectFailed(err)
	(tag, r1) = Wire.reader(answer).u8() ? |p| WireError(p)
	match tag {
		0 => {
			{} = r1.finish() ? |p| WireError(p)
			Ok({})
		}
		1 => {
			(slot, rest) = r1.str_strict() ? |p| WireError(p)
			{} = rest.finish() ? |p| WireError(p)
			Err(MissingSlot(slot))
		}
		2 => {
			(reason, rest) = r1.str_strict() ? |p| WireError(p)
			{} = rest.finish() ? |p| WireError(p)
			Err(FetchFailed(reason))
		}
		3 => {
			(reason, rest) = r1.str_strict() ? |p| WireError(p)
			{} = rest.finish() ? |p| WireError(p)
			Err(CompileFailed(reason))
		}
		4 => {
			(expected, r2) = r1.str_strict() ? |p| WireError(p)
			(found, rest) = r2.str_strict() ? |p| WireError(p)
			{} = rest.finish() ? |p| WireError(p)
			Err(ProtocolMismatch({ expected, found }))
		}
		5 => {
			(reason, rest) = r1.str_strict() ? |p| WireError(p)
			{} = rest.finish() ? |p| WireError(p)
			Err(BootDecodeFailed(reason))
		}
		6 => {
			(reason, rest) = r1.str_strict() ? |p| WireError(p)
			{} = rest.finish() ? |p| WireError(p)
			Err(Crashed(reason))
		}
		_ => Err(WireError(WireMismatch({ value: 1, wanted: "a sub-app mount status tag (0..6)", found: "u8(${tag.to_str()})" })))
	}
}

decode_slot_event : List(U8), (List(U8) -> Try(out, err)) -> SubApp.Event(out, err)
decode_slot_event = |bytes, decode|
	match Wire.reader(bytes).u8() {
		Err(p) => WireError(p)
		Ok((1, r1)) =>
			match r1.bytes() {
				Err(p) => WireError(p)
				Ok((payload, rest)) =>
					match rest.finish() {
						Err(p) => WireError(p)
						Ok({}) => Message(decode(payload))
					}
			}
		Ok((2, r1)) =>
			match r1.str_strict() {
				Err(p) => WireError(p)
				Ok((reason, rest)) =>
					match rest.finish() {
						Err(p) => WireError(p)
						Ok({}) => ProtocolError(reason)
					}
			}
		Ok((3, r1)) =>
			match r1.str_strict() {
				Err(p) => WireError(p)
				Ok((reason, rest)) =>
					match rest.finish() {
						Err(p) => WireError(p)
						Ok({}) => Crashed(reason)
					}
			}
		Ok((4, r1)) =>
			match r1.finish() {
				Err(p) => WireError(p)
				Ok({}) => Unmounted
			}
		Ok((tag, _)) => WireError(WireMismatch({ value: 1, wanted: "a sub-app event tag (1..4)", found: "u8(${tag.to_str()})" }))
	}

## Mount replies decode every typed outcome and reject trailing or unknown tags.
expect {
	framed = |w| [0].concat(w.done())
	observed = {
		ok: decode_mount_reply(framed(Wire.writer({}).u8(0))),
		missing: decode_mount_reply(framed(Wire.writer({}).u8(1).str("main"))),
		fetch: decode_mount_reply(framed(Wire.writer({}).u8(2).str("404"))),
		compile: decode_mount_reply(framed(Wire.writer({}).u8(3).str("bad wasm"))),
		mismatch: decode_mount_reply(framed(Wire.writer({}).u8(4).str("v2").str("v1"))),
		boot: decode_mount_reply(framed(Wire.writer({}).u8(5).str("bad boot"))),
		crashed: decode_mount_reply(framed(Wire.writer({}).u8(6).str("trap"))),
		bad_tag: decode_mount_reply(framed(Wire.writer({}).u8(9))),
	}
	Str.inspect(observed) == Str.inspect({
		ok: Ok({}),
		missing: Err(MissingSlot("main")),
		fetch: Err(FetchFailed("404")),
		compile: Err(CompileFailed("bad wasm")),
		mismatch: Err(ProtocolMismatch({ expected: "v2", found: "v1" })),
		boot: Err(BootDecodeFailed("bad boot")),
		crashed: Err(Crashed("trap")),
		bad_tag: Err(WireError(WireMismatch({ value: 1.U64, wanted: "a sub-app mount status tag (0..6)", found: "u8(9)" }))),
	})
}

## Slot subscription events decode outbound payloads, protocol errors, crashes, and unmounts.
expect {
	decode_num = |bytes| Wire.reader(bytes).u32().map_ok(|(n, _)| n).map_err(|_| "bad")
	sub = SubApp.listen({ slot: "main", decode: decode_num, on_event: |ev| ev })
	observed = {
		msg_ok: sub.deliver(Wire.writer({}).u8(1).bytes(Wire.writer({}).u32(42).done()).done()),
		msg_err: sub.deliver(Wire.writer({}).u8(1).bytes([99]).done()),
		proto_err: sub.deliver(Wire.writer({}).u8(2).str("bad inbound").done()),
		crashed: sub.deliver(Wire.writer({}).u8(3).str("oom").done()),
		unmounted: sub.deliver(Wire.writer({}).u8(4).done()),
	}
	Str.inspect(observed) == Str.inspect({
		msg_ok: Message(Ok(42.U32)),
		msg_err: Message(Err("bad")),
		proto_err: ProtocolError("bad inbound"),
		crashed: Crashed("oom"),
		unmounted: Unmounted,
	})
}

## Mount effects are keyed per slot so navigating away aborts stale downloads.
expect SubApp.mount({ slot: "panel", url: "/panel.wasm", protocol: "v1", boot: [], on_result: |r| r }).key() == Ok("joy/subapp/mount/panel")
