## Shared typed contract compiled into both the shell and every sub-app.
## Changing any type or codec breaks compilation on both sides until updated.
import wire.Wire

Protocol := [].{
	version : Str
	version = "subapps-demo-v1"

	Theme : [Light, Dark]

	Boot : { workspace : Str, theme : Theme }

	Inbound : [SetTheme(Theme), Ping(U32)]

	Outbound : [StatusChanged(Str), Pong(U32), RequestClose]

	encode_boot : Boot -> List(U8)
	encode_boot = |{ workspace, theme }|
		Wire.writer({}).str(workspace).u8(theme_tag(theme)).done()

	decode_boot : List(U8) -> Try(Boot, Str)
	decode_boot = |bytes| {
		(workspace, r1) = Wire.reader(bytes).str_strict() ? Wire.explain
		(tag, rest) = r1.u8() ? Wire.explain
		{} = rest.finish() ? Wire.explain
		theme = decode_theme(tag)?
		Ok({ workspace, theme })
	}

	encode_inbound : Inbound -> List(U8)
	encode_inbound = |msg|
		match msg {
			SetTheme(theme) => Wire.writer({}).u8(1).u8(theme_tag(theme)).done()
			Ping(seq) => Wire.writer({}).u8(2).u32(seq).done()
		}

	decode_inbound : List(U8) -> Try(Inbound, Str)
	decode_inbound = |bytes| {
		(tag, r1) = Wire.reader(bytes).u8() ? Wire.explain
		match tag {
			1 => {
				(t, rest) = r1.u8() ? Wire.explain
				{} = rest.finish() ? Wire.explain
				Ok(SetTheme(decode_theme(t)?))
			}
			2 => {
				(seq, rest) = r1.u32() ? Wire.explain
				{} = rest.finish() ? Wire.explain
				Ok(Ping(seq))
			}
			_ => Err("unknown inbound tag ${tag.to_str()}")
		}
	}

	encode_outbound : Outbound -> List(U8)
	encode_outbound = |ev|
		match ev {
			StatusChanged(summary) => Wire.writer({}).u8(1).str(summary).done()
			Pong(seq) => Wire.writer({}).u8(2).u32(seq).done()
			RequestClose => Wire.writer({}).u8(3).done()
		}

	decode_outbound : List(U8) -> Try(Outbound, Str)
	decode_outbound = |bytes| {
		(tag, r1) = Wire.reader(bytes).u8() ? Wire.explain
		match tag {
			1 => {
				(summary, rest) = r1.str_strict() ? Wire.explain
				{} = rest.finish() ? Wire.explain
				Ok(StatusChanged(summary))
			}
			2 => {
				(seq, rest) = r1.u32() ? Wire.explain
				{} = rest.finish() ? Wire.explain
				Ok(Pong(seq))
			}
			3 => {
				{} = r1.finish() ? Wire.explain
				Ok(RequestClose)
			}
			_ => Err("unknown outbound tag ${tag.to_str()}")
		}
	}
}

theme_tag : Protocol.Theme -> U8
theme_tag = |theme|
	match theme {
		Light => 0
		Dark => 1
	}

decode_theme : U8 -> Try(Protocol.Theme, Str)
decode_theme = |tag|
	match tag {
		0 => Ok(Light)
		1 => Ok(Dark)
		_ => Err("unknown theme tag ${tag.to_str()}")
	}

## Every shared contract type round-trips losslessly and rejects unknown tags.
expect {
	boot = { workspace: "Studio", theme: Dark }
	observed = {
		boot: Protocol.decode_boot(Protocol.encode_boot(boot)),
		theme: Protocol.decode_inbound(Protocol.encode_inbound(SetTheme(Light))),
		ping: Protocol.decode_inbound(Protocol.encode_inbound(Ping(7))),
		status: Protocol.decode_outbound(Protocol.encode_outbound(StatusChanged("2 notes"))),
		pong: Protocol.decode_outbound(Protocol.encode_outbound(Pong(7))),
		close: Protocol.decode_outbound(Protocol.encode_outbound(RequestClose)),
		bad: Protocol.decode_outbound([1, 99]),
	}
	Str.inspect(observed) == Str.inspect({
		boot: Ok(boot),
		theme: Ok(SetTheme(Light)),
		ping: Ok(Ping(7.U32)),
		status: Ok(StatusChanged("2 notes")),
		pong: Ok(Pong(7.U32)),
		close: Ok(RequestClose),
		bad: Err("unknown outbound tag 99"),
	})
}
