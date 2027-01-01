app [Model, Msg, init, subscriptions, update, view] {
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.3/pecL4axLGH6BzfhWACbGWzU1bg8CtKpXWqMrG5KijLh.tar.zst",
	pf: platform "../../platform/main.roc",
}

import html.Html exposing [div, input, li, text, ul]
import html.Attribute exposing [on_input, placeholder]
import pf.Effect

Model : { messages : List(Msg) }

Msg : [UserTypedNewGuest(Str)]

init : Str -> (Model, List(Effect(Msg)))
init = |_flags| ({ messages: [] }, [])

update : Model, Msg -> (Model, List(Effect(Msg)))
update = |model, msg|
	({ messages: List.append(model.messages, msg) }, [])

view : Model -> Html(Msg)
view = |model|
	div(
		[],
		[
			input([
				placeholder("Type here"),
				on_input(|typed| UserTypedNewGuest(typed)),
			]),
			ul([], List.map(model.messages, message_row)),
		],
	)

message_row : Msg -> Html(Msg)
message_row = |msg| li([], [text(Str.inspect(msg))])

subscriptions = |_model| []
