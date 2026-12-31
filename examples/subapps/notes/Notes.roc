## Pure note-taking sub-app logic: no platform dependency, directly testable.
import api.Protocol
import html.Attribute exposing [attribute, on_click, on_input, value]
import html.Html exposing [button, div, h2, input, li, p, text, ul]

Notes := [].{
	Model : { workspace : Str, theme : Protocol.Theme, draft : Str, items : List(Str) }

	Msg : [DraftChanged(Str), AddNote, CloseClicked]

	init : Protocol.Boot -> (Model, List(Protocol.Outbound))
	init = |{ workspace, theme }| (
		{ workspace, theme, draft: "", items: ["Welcome to ${workspace}"] },
		[StatusChanged("Notes: 1 item")],
	)

	update : Model, Msg -> (Model, List(Protocol.Outbound))
	update = |model, msg|
		match msg {
			DraftChanged(next) => ({ ..model, draft: next }, [])
			AddNote => {
				trimmed = model.draft.trim()
				if trimmed.is_empty() {
					(model, [])
				} else {
					items = model.items.append(trimmed)
					({ ..model, draft: "", items }, [StatusChanged("Notes: ${items.len().to_str()} items")])
				}
			}
			CloseClicked => (model, [RequestClose])
		}

	on_inbound : Model, Protocol.Inbound -> (Model, List(Protocol.Outbound))
	on_inbound = |model, inbound|
		match inbound {
			SetTheme(theme) => ({ ..model, theme }, [])
			Ping(seq) => (model, [Pong(seq)])
		}

	view : Model -> Html(Msg)
	view = |model| {
		theme_name = match model.theme {
			Light => "light"
			Dark => "dark"
		}
		div(
			[attribute("data-subapp", "notes"), attribute("data-theme", theme_name)],
			[
				h2([], [text("Notes (${model.workspace}, ${theme_name})")]),
				input([attribute("aria-label", "New note"), value(model.draft), on_input(|s| DraftChanged(s))]),
				button([on_click(AddNote)], [text("Add note")]),
				button([on_click(CloseClicked)], [text("Close panel")]),
				ul([], model.items.map(|item| li([], [text(item)]))),
				p([], [text("Total: ${model.items.len().to_str()}")]),
			],
		)
	}
}

## Adding a note updates the list and publishes a typed StatusChanged event.
expect {
	(m0, out0) = Notes.init({ workspace: "Studio", theme: Light })
	(m1, _) = Notes.update(m0, DraftChanged("Buy milk"))
	(m2, out2) = Notes.update(m1, AddNote)
	(m3, out3) = Notes.on_inbound(m2, Ping(9))
	Str.inspect({ out0, items: m3.items, out2, out3 }) == Str.inspect({
		out0: [StatusChanged("Notes: 1 item")],
		items: ["Welcome to Studio", "Buy milk"],
		out2: [StatusChanged("Notes: 2 items")],
		out3: [Pong(9.U32)],
	})
}
