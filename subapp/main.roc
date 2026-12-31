# Do not run `roc fmt` on this file: roc fmt sorts `requires` alphabetically,
# which moves `decode_boot` ahead of the `for` clause that introduces `Boot`,
# `Inbound` and `Outbound`.
platform ""
	requires {
		[Model : model, Msg : msg, Boot : boot, Inbound : inbound, Outbound : outbound] for init : boot -> (model, List(Effect(msg)), List(outbound)),
		decode_boot : List(U8) -> Try(Boot, Str),
		decode_inbound : List(U8) -> Try(Inbound, Str),
		encode_outbound : Outbound -> List(U8),
		on_inbound : Model, Inbound -> (Model, List(Effect(Msg)), List(Outbound)),
		protocol : Str,
		subscriptions : Model -> List(Sub(Msg)),
		update : Model, Msg -> (Model, List(Effect(Msg)), List(Outbound)),
		view : Model -> Html(Msg)
	}
	exposes [Clipboard, Console, DOM, Effect, Http, Keyboard, Lazy, Media, Sub, Time, WebCrypto, Wire]
	packages {
		html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	}
	provides {
		"roc_drop_bytes": drop_bytes_for_host,
		"roc_drop_bytes_callback": drop_bytes_callback_for_host,
		"roc_drop_cmds": drop_effects_for_host,
		"roc_drop_file_callback": drop_file_callback_for_host,
		"roc_drop_key_callback": drop_key_callback_for_host,
		"roc_drop_model": drop_model_for_host,
		"roc_drop_pointer_callback": drop_pointer_callback_for_host,
		"roc_drop_subs": drop_subs_for_host,
		"roc_drop_view": drop_view_for_host,
		"roc_init": init_for_host,
		"roc_render": view_for_host,
		"roc_subs": subs_for_host,
		"roc_update": update_for_host,
	}
	targets: {
		inputs_dir: "targets/",
		wasm32: {
			inputs: ["host.wasm", app],
			output: Shared,
			exports: ["start", "dispatch", "dispatch_bytes", "dispatch_file", "dispatch_key", "dispatch_pointer", "dispatch_sub_bytes", "drop_call_cb", "dispatch_value", "hold_render", "release_render", "cmd_ptr", "cmd_len", "effects_ptr", "effects_len", "effects_clear", "log_ptr", "log_len", "log_clear", "crash_ptr", "crash_len", "js_alloc", "heap_used", "dealloc_miss", "alloc_stat", "lazy_forces", "lazy_entries", "patch_ops", "bench_phase_ms"],
		},
	}

import html.Html
import Effect
import Sub
import Http
import Time
import Keyboard
import Console
import DOM
import Clipboard
import WebCrypto
import Media
import Wire
import Lazy

# Companion sub-app platform ("baby-joy"): links the same host.wasm as Joy,
# omits page-global capabilities (Navigation, Port, SubApp), and enforces a
# typed Boot / Inbound / Outbound contract plus a runtime protocol check.

SubModel : [Running(Model), Rejected]

SubMsg : [Child(Msg), HostInbound(List(U8)), InboundWireError(Str)]

init_for_host : Str -> (Box(SubModel), List(Effect(SubMsg)))
init_for_host = |flags| {
	(incoming_protocol, boot_hex) =
		match flags.split_first("\n") {
			Ok({ before, after }) => (before, after)
			Err(_) => (flags, "")
		}
	if incoming_protocol != protocol {
		reject = Effect.send(
			"joy/subapp/child_rejected",
			Wire.writer({}).str("protocol_mismatch").str(protocol).str(incoming_protocol).done(),
		)
		return (Box.box(Rejected), [reject])
	}
	match hex_decode(boot_hex) {
		Err(reason) => {
			reject = Effect.send(
				"joy/subapp/child_rejected",
				Wire.writer({}).str("boot_decode_failed").str(reason).done(),
			)
			(Box.box(Rejected), [reject])
		}
		Ok(boot_bytes) =>
			match decode_boot(boot_bytes) {
				Err(reason) => {
					reject = Effect.send(
						"joy/subapp/child_rejected",
						Wire.writer({}).str("boot_decode_failed").str(reason).done(),
					)
					(Box.box(Rejected), [reject])
				}
				Ok(boot) => {
					(model, effects, outbounds) = init(boot)
					ready = Effect.send("joy/subapp/child_ready", Wire.writer({}).str(protocol).done())
					(Box.box(Running(model)), [ready].concat(outbound_effects(outbounds)).concat(Effect.map_all(effects, |m| Child(m))))
				}
			}
	}
}

update_for_host : Box(SubModel), Box(SubMsg) -> (Box(SubModel), List(Effect(SubMsg)))
update_for_host = |boxed_model, boxed_msg|
	match (Box.unbox(boxed_model), Box.unbox(boxed_msg)) {
		(Running(model), Child(msg)) => {
			(next, effects, outbounds) = update(model, msg)
			(Box.box(Running(next)), outbound_effects(outbounds).concat(Effect.map_all(effects, |m| Child(m))))
		}
		(Running(model), HostInbound(bytes)) =>
			match decode_inbound(bytes) {
				Ok(inbound) => {
					(next, effects, outbounds) = on_inbound(model, inbound)
					(Box.box(Running(next)), outbound_effects(outbounds).concat(Effect.map_all(effects, |m| Child(m))))
				}
				Err(reason) =>
					(
						Box.box(Running(model)),
						[Effect.send("joy/subapp/child_protocol_error", Wire.writer({}).str(reason).done())],
					)
			}
		(Running(model), InboundWireError(reason)) =>
			(
				Box.box(Running(model)),
				[Effect.send("joy/subapp/child_protocol_error", Wire.writer({}).str(reason).done())],
			)
		(Rejected, _) => (Box.box(Rejected), [])
	}

view_for_host : Box(SubModel) -> Html(SubMsg)
view_for_host = |boxed|
	match Box.unbox(boxed) {
		Running(model) => Html.map(view(model), |m| Child(m))
		Rejected => Html.text("")
	}

subs_for_host : Box(SubModel) -> List(Sub(SubMsg))
subs_for_host = |boxed|
	match Box.unbox(boxed) {
		Running(model) =>
			[Sub.listen("joy/subapp/child_in", [], decode_host_frame)].concat(Sub.map_all(subscriptions(model), |m| Child(m)))
		Rejected => []
	}

outbound_effects : List(Outbound) -> List(Effect(SubMsg))
outbound_effects = |outbounds|
	outbounds.map(|out| Effect.send("joy/subapp/child_out", Wire.writer({}).bytes(encode_outbound(out)).done()))

decode_host_frame : List(U8) -> SubMsg
decode_host_frame = |frame|
	match Wire.reader(frame).bytes() {
		Ok((payload, rest)) =>
			match rest.finish() {
				Ok({}) => HostInbound(payload)
				Err(problem) => InboundWireError(Wire.explain(problem))
			}
		Err(problem) => InboundWireError(Wire.explain(problem))
	}

hex_decode : Str -> Try(List(U8), Str)
hex_decode = |hex| {
	bytes = hex.to_utf8()
	if bytes.len() % 2 != 0 {
		return Err("boot hex payload has odd length")
	}
	var $out = List.with_capacity(bytes.len() // 2)
	var $i = 0
	while $i < bytes.len() {
		hi = hex_nibble(bytes.get($i) ?? 0)?
		lo = hex_nibble(bytes.get($i + 1) ?? 0)?
		$out = $out.append(hi * 16 + lo)
		$i = $i + 2
	}
	Ok($out)
}

hex_nibble : U8 -> Try(U8, Str)
hex_nibble = |b|
	if b >= '0' and b <= '9' {
		Ok(b - '0')
	} else if b >= 'a' and b <= 'f' {
		Ok(b - 'a' + 10)
	} else if b >= 'A' and b <= 'F' {
		Ok(b - 'A' + 10)
	} else {
		Err("invalid hex byte in boot payload")
	}

drop_model_for_host : Box(SubModel) -> {}
drop_model_for_host = |_| {}

drop_view_for_host : Html(SubMsg) -> {}
drop_view_for_host = |_| {}

drop_effects_for_host : List(Effect(SubMsg)) -> {}
drop_effects_for_host = |_| {}

drop_subs_for_host : List(Sub(SubMsg)) -> {}
drop_subs_for_host = |_| {}

drop_key_callback_for_host : Box(({ key : Str, code : Str, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool, repeat : Bool, is_composing : Bool } -> Box(SubMsg))) -> {}
drop_key_callback_for_host = |_| {}

drop_pointer_callback_for_host : Box(({ client_x : F64, client_y : F64, page_x : F64, page_y : F64, offset_x : F64, offset_y : F64, button : U8, buttons : U8, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool } -> Box(SubMsg))) -> {}
drop_pointer_callback_for_host = |_| {}

drop_file_callback_for_host : Box(({ id : U32, name : Str, mime : Str, size : U64 } -> Box(SubMsg))) -> {}
drop_file_callback_for_host = |_| {}

drop_bytes_callback_for_host : Box((List(U8) -> Box(SubMsg))) -> {}
drop_bytes_callback_for_host = |_| {}

drop_bytes_for_host : List(U8) -> {}
drop_bytes_for_host = |_| {}
