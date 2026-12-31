app [Model, Msg, init, subscriptions, update, view] {
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	pf: platform "../../../platform/main.roc",
}

import Lab
import html.Html
import pf.Console
import pf.Effect

# The client half of the hydration lab: the view lives in Lab.roc, which
# ssr.roc renders into the pages this app boots over (see ssr.roc).
Model : Lab.Model

Msg : Lab.Msg

subscriptions = |_model| []

init : Str -> (Model, List(Effect(Msg)))
init = |flags|
	match Lab.decode(flags) {
		Ok(model) => (model, [])
		Err(e) => (Lab.default, [Console.log("hydrate_lab: could not parse the flags: ${Str.inspect(e)}")])
	}

update : Model, Msg -> (Model, List(Effect(Msg)))
update = |model, msg| (Lab.update(model, msg), [])

view : Model -> Html(Msg)
view = |model| Lab.view(model)
