app [Model, Msg, init, subscriptions, update, view] {
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	pf: platform "../../platform/main.roc",
}

import html.Html exposing [button, text]
import html.Attribute exposing [on_click]
import pf.Effect
import pf.Media

# Fixture for check_runtime_features.mjs: an app that only plays a media
# element, so its runtime.js must hold Media.play's code and none of the
# rest of Media's.

Model : {}

Msg : [UserClickedPlay, Played(Try({}, Media.Problem))]

subscriptions = |_model| []

init : Str -> (Model, List(Effect(Msg)))
init = |_| ({}, [])

update : Model, Msg -> (Model, List(Effect(Msg)))
update = |model, msg|
	match msg {
		UserClickedPlay => (model, [Media.play("#clip", |done| Played(done))])
		Played(_) => (model, [])
	}

view : Model -> Html.Html(Msg)
view = |_| button([on_click(UserClickedPlay)], [text("Play")])
