## Top-level shell app: boots without importing any sub-app's code or views,
## and streams sub-app modules into its workspace slot on demand.
app [Model, Msg, init, subscriptions, update, view] {
	api: "../api/main.roc",
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	pf: platform "../../../platform/main.roc",
}

import api.Protocol
import html.Attribute exposing [attribute, on_click]
import html.Html exposing [button, div, h1, nav, p, text]
import pf.Effect
import pf.Sub
import pf.SubApp

Section : [None, Notes, Calculator, Stale]

MountState : [Idle, Loading(Section), Mounted(Section), Failed(Str)]

Model : {
	workspace : Str,
	theme : Protocol.Theme,
	mount_state : MountState,
	status : Str,
	last_pong : U32,
	ping_seq : U32,
}

Msg : [
	OpenSection(Section),
	PrefetchSection(Section),
	CloseSection,
	ToggleTheme,
	SendPing,
	MountFinished(Section, Try({}, SubApp.MountError)),
	SlotEvent(SubApp.Event(Protocol.Outbound, Str)),
]

slot_name : Str
slot_name = "workspace"

section_url : Section -> Str
section_url = |section|
	match section {
		Notes => "/subapps/notes.wasm"
		Calculator => "/subapps/calculator.wasm"
		Stale => "/subapps/stale.wasm"
		None => ""
	}

init : Str -> (Model, List(Effect(Msg)))
init = |flags| (
	{
		workspace: if flags.is_empty() {
			"Studio"
		} else {
			flags
		},
		theme: Light,
		mount_state: Idle,
		status: "Ready",
		last_pong: 0,
		ping_seq: 0,
	},
	[],
)

update : Model, Msg -> (Model, List(Effect(Msg)))
update = |model, msg|
	match msg {
		PrefetchSection(section) =>
			if section == None {
				(model, [])
			} else {
				(model, [SubApp.prefetch(section_url(section))])
			}
		OpenSection(section) =>
			if section == None {
				({ ..model, mount_state: Idle, status: "Ready" }, [SubApp.unmount(slot_name)])
			} else {
				boot = Protocol.encode_boot({ workspace: model.workspace, theme: model.theme })
				(
					{ ..model, mount_state: Loading(section), status: "Loading..." },
					[
						SubApp.mount({
							slot: slot_name,
							url: section_url(section),
							protocol: Protocol.version,
							boot,
							on_result: |res| MountFinished(section, res),
						}),
					],
				)
			}
		CloseSection =>
			({ ..model, mount_state: Idle, status: "Closed" }, [SubApp.unmount(slot_name)])
		ToggleTheme => {
			theme = match model.theme {
				Light => Dark
				Dark => Light
			}
			effects = match model.mount_state {
				Mounted(_) => [SubApp.send({ slot: slot_name, bytes: Protocol.encode_inbound(SetTheme(theme)) })]
				_ => []
			}
			({ ..model, theme }, effects)
		}
		SendPing => {
			seq = model.ping_seq + 1
			effects = match model.mount_state {
				Mounted(_) => [SubApp.send({ slot: slot_name, bytes: Protocol.encode_inbound(Ping(seq)) })]
				_ => []
			}
			({ ..model, ping_seq: seq }, effects)
		}
		MountFinished(section, Ok({})) =>
			({ ..model, mount_state: Mounted(section) }, [])
		MountFinished(_, Err(err)) =>
			({ ..model, mount_state: Failed(format_mount_error(err)), status: "Mount failed" }, [])
		SlotEvent(Message(Ok(StatusChanged(summary)))) =>
			({ ..model, status: summary }, [])
		SlotEvent(Message(Ok(Pong(seq)))) =>
			({ ..model, last_pong: seq }, [])
		SlotEvent(Message(Ok(RequestClose))) =>
			({ ..model, mount_state: Idle, status: "Closed by sub-app" }, [SubApp.unmount(slot_name)])
		SlotEvent(Message(Err(reason))) =>
			({ ..model, status: "Decode error: ${reason}" }, [])
		SlotEvent(ProtocolError(reason)) =>
			({ ..model, status: "Child protocol error: ${reason}" }, [])
		SlotEvent(Crashed(reason)) =>
			({ ..model, mount_state: Failed("Crashed: ${reason}"), status: "Sub-app crashed" }, [])
		SlotEvent(Unmounted) =>
			(model, [])
		SlotEvent(WireError(problem)) =>
			({ ..model, status: "Wire error: ${Str.inspect(problem)}" }, [])
	}

format_mount_error : SubApp.MountError -> Str
format_mount_error = |err|
	match err {
		MissingSlot(name) => "missing slot ${name}"
		FetchFailed(reason) => "fetch failed: ${reason}"
		CompileFailed(reason) => "compile failed: ${reason}"
		ProtocolMismatch({ expected, found }) => "protocol mismatch: expected ${expected}, got ${found}"
		BootDecodeFailed(reason) => "boot decode failed: ${reason}"
		Crashed(reason) => "crashed on boot: ${reason}"
		EffectFailed({ name, message }) => "${name}: ${message}"
		WireError(problem) => "wire error: ${Str.inspect(problem)}"
	}

view : Model -> Html(Msg)
view = |model| {
	theme_name = match model.theme {
		Light => "light"
		Dark => "dark"
	}
	banner = match model.mount_state {
		Idle => "No sub-app open"
		Loading(_) => "Streaming sub-app..."
		Mounted(_) => "Sub-app active"
		Failed(reason) => "Error: ${reason}"
	}
	div(
		[attribute("data-shell-theme", theme_name)],
		[
			h1([], [text("Shell (${model.workspace})")]),
			nav(
				[],
				[
					button([on_click(PrefetchSection(Notes))], [text("Prefetch Notes")]),
					button([on_click(OpenSection(Notes))], [text("Open Notes")]),
					button([on_click(OpenSection(Calculator))], [text("Open Calculator")]),
					button([on_click(OpenSection(Stale))], [text("Open Stale")]),
					button([on_click(ToggleTheme)], [text("Toggle Theme")]),
					button([on_click(SendPing)], [text("Ping")]),
					button([on_click(CloseSection)], [text("Close")]),
				],
			),
			p([attribute("data-testid", "shell-status")], [text("Status: ${model.status}")]),
			p([attribute("data-testid", "shell-banner")], [text(banner)]),
			p([attribute("data-testid", "shell-pong")], [text("Pong: ${model.last_pong.to_str()}")]),
			SubApp.slot(slot_name, [attribute("data-testid", "workspace-slot")]),
		],
	)
}

subscriptions : Model -> List(Sub(Msg))
subscriptions = |_| [
	SubApp.listen({
		slot: slot_name,
		decode: Protocol.decode_outbound,
		on_event: |ev| SlotEvent(ev),
	}),
]
