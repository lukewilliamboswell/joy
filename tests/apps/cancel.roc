app [Model, Msg, init, subscriptions, update, view] {
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	pf: platform "../../platform/main.roc",
}

import html.Html exposing [button, div, p, text]
import html.Attribute exposing [id, on_click]
import pf.Effect
import pf.Http
import pf.Time

# Test app for generic cancellable effects:
# - Superseding a keyed HTTP request aborts the first and delivers only the second.
# - Effect.cancel(key) aborts an in-flight keyed HTTP request.
# - Effect.cancel(key) cancels a keyed Time.after timer.
# - Long key (>23 bytes) exercises heap-allocated Str ownership in host/effects_clear.

Model : {
	result : Str,
	updates : U64,
	timer_fired : U64,
}

Msg : [
	FetchFirst,
	FetchSecond,
	CancelFetch,
	StartLongKey,
	CancelLongKey,
	GotResponse(Str, Try(Http.Response, [HttpErr([Timeout, NetworkError])])),
	StartTimer,
	CancelTimer,
	TimerFired(I64),
]

subscriptions = |_model| []

init : Str -> (Model, List(Effect(Msg)))
init = |_| ({ result: "idle", updates: 0, timer_fired: 0 }, [])

update : Model, Msg -> (Model, List(Effect(Msg)))
update = |model, msg|
	match msg {
		FetchFirst =>
			(model, [Effect.with_key(Http.get("/first", |r| GotResponse("first", r)), "req")])

		FetchSecond =>
			(model, [Effect.with_key(Http.get("/second", |r| GotResponse("second", r)), "req")])

		CancelFetch =>
			(model, [Effect.cancel("req")])

		StartLongKey =>
			(model, [Effect.with_key(Http.get("/long", |r| GotResponse("long", r)), "cancellation-key-over-24-bytes-long")])

		CancelLongKey =>
			(model, [Effect.cancel("cancellation-key-over-24-bytes-long")])

		GotResponse(label, Ok(resp)) =>
			({ ..model, result: "${label}:${Str.from_utf8_lossy(resp.body)}", updates: model.updates + 1 }, [])

		GotResponse(label, Err(_)) =>
			({ ..model, result: "${label}:err", updates: model.updates + 1 }, [])

		StartTimer =>
			(model, [Effect.with_key(Time.after(500, |ms| TimerFired(ms)), "timer")])

		CancelTimer =>
			(model, [Effect.cancel("timer")])

		TimerFired(_) =>
			({ ..model, timer_fired: model.timer_fired + 1, updates: model.updates + 1 }, [])
	}

view : Model -> Html(Msg)
view = |model|
	div(
		[],
		[
			button([id("fetch-first"), on_click(FetchFirst)], [text("Fetch 1")]),
			button([id("fetch-second"), on_click(FetchSecond)], [text("Fetch 2")]),
			button([id("cancel-fetch"), on_click(CancelFetch)], [text("Cancel Fetch")]),
			button([id("start-long"), on_click(StartLongKey)], [text("Start Long")]),
			button([id("cancel-long"), on_click(CancelLongKey)], [text("Cancel Long")]),
			button([id("start-timer"), on_click(StartTimer)], [text("Start Timer")]),
			button([id("cancel-timer"), on_click(CancelTimer)], [text("Cancel Timer")]),
			p([id("result")], [text("Result: ${model.result}")]),
			p([id("updates")], [text("Updates: ${model.updates.to_str()}")]),
			p([id("timer-fired")], [text("Timers: ${model.timer_fired.to_str()}")]),
		],
	)
