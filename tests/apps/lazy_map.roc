app [Model, Msg, init, subscriptions, update, view] {
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	pf: platform "../../platform/main.roc",
}

import html.Html
import html.Attribute
import pf.Effect
import pf.Lazy
import pf.Sub

Model : { step : [Single, Double], value : U32, edits : U32 }

Msg : [Edited, Switched, Clicked(U32)]

init : Str -> (Model, List(Effect(Msg)))
init = |_| ({ step: Single, value: 0, edits: 0 }, [])

subscriptions : Model -> List(Sub(Msg))
subscriptions = |_| []

update : Model, Msg -> (Model, List(Effect(Msg)))
update = |model, msg| match msg {
	Edited => ({ ..model, edits: model.edits + 1 }, [])
	Switched => ({ ..model, step: Double }, [])
	Clicked(value) => ({ ..model, value }, [])
}

child : U32 -> Html(U32)
child = |value| Html.button([Attribute.id("action"), Attribute.on_click(value)], [Html.text(value.to_str())])

single : U32 -> Html(Msg)
single = Lazy.map(|value| Clicked(value + 1), child)

double : U32 -> Html(Msg)
double = Lazy.map(|value| Clicked(value + 2), child)

view : Model -> Html(Msg)
view = |model| Html.div(
	[],
	[
		Html.button([Attribute.id("edit"), Attribute.on_click(Edited)], [Html.text(model.edits.to_str())]),
		Html.button([Attribute.id("switch"), Attribute.on_click(Switched)], [Html.text("Change step")]),
		match model.step {
			Single => single(model.value)
			Double => double(model.value)
		},
	],
)
