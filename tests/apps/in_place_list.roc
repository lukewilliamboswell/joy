app [Model, Msg, init, subscriptions, update, view] {
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.3/pecL4axLGH6BzfhWACbGWzU1bg8CtKpXWqMrG5KijLh.tar.zst",
	pf: platform "../../platform/main.roc",
}

import html.Attribute exposing [attribute, on_click]
import html.Html exposing [button, div, p, text]
import pf.Effect
import pf.Lazy
import pf.Sub
import pf.Versioned

Mode : [Plain, PointerLazy, VersionedMemo, VersionedMapped, TabA, TabB]

Model : {
	items : List(I64),
	versioned : Versioned(List(I64)),
	tab_a : Versioned(List(I64)),
	tab_b : Versioned(List(I64)),
	ticks : I64,
	mode : Mode,
}

Msg : [MutateItems, MutateVersioned, Tick, SetMode(Mode)]

init : Str -> (Model, List(Effect(Msg)))
init = |_| (
	{
		items: List.repeat(0, 10_000),
		versioned: Versioned.init(1, List.repeat(0, 10_000)),
		tab_a: Versioned.init(10, [111]),
		tab_b: Versioned.init(20, [222]),
		ticks: 0,
		mode: Plain,
	},
	[],
)

update : Model, Msg -> (Model, List(Effect(Msg)))
update = |model, msg|
	match msg {
		MutateItems => {
			{ items, versioned, tab_a, tab_b, ticks, mode } = model
			head = items.get(0) ?? 0
			next = items.set(0, head + 1) ?? []
			({ items: next, versioned, tab_a, tab_b, ticks, mode }, [])
		}
		MutateVersioned => {
			{ items, versioned, tab_a, tab_b, ticks, mode } = model
			(xs, tok) = versioned.take()
			head = xs.get(0) ?? 0
			next = Versioned.commit(tok, xs.set(0, head + 1) ?? [])
			({ items, versioned: next, tab_a, tab_b, ticks, mode }, [])
		}
		Tick => ({ ..model, ticks: model.ticks + 1 }, [])
		SetMode(mode) => ({ ..model, mode }, [])
	}

render_summary : List(I64) -> Html(Msg)
render_summary = |items| {
	head = items.get(0) ?? 0
	p([attribute("data-testid", "summary")], [text("head=${head.to_str()} len=${items.len().to_str()}")])
}

render_child : List(I64) -> Html([ChildClicked])
render_child = |items| {
	head = items.get(0) ?? 0
	p([attribute("data-testid", "summary"), on_click(ChildClicked)], [text("mapped head=${head.to_str()} len=${items.len().to_str()}")])
}

view : Model -> Html(Msg)
view = |model|
	div(
		[],
		[
			button([on_click(MutateItems)], [text("Mutate items")]),
			button([on_click(MutateVersioned)], [text("Mutate versioned")]),
			button([on_click(Tick)], [text("Tick")]),
			button([on_click(SetMode(Plain))], [text("Mode Plain")]),
			button([on_click(SetMode(PointerLazy))], [text("Mode Lazy")]),
			button([on_click(SetMode(VersionedMemo))], [text("Mode Versioned")]),
			button([on_click(SetMode(VersionedMapped))], [text("Mode Mapped")]),
			button([on_click(SetMode(TabA))], [text("Mode TabA")]),
			button([on_click(SetMode(TabB))], [text("Mode TabB")]),
			p([attribute("data-testid", "ticks")], [text("ticks=${model.ticks.to_str()}")]),
			match model.mode {
				Plain => render_summary(model.items)
				PointerLazy => Html.lazy(render_summary, model.items)
				VersionedMemo => Lazy.versioned(model.versioned, render_summary)
				VersionedMapped => Html.map(Lazy.versioned(model.versioned, render_child), |_| Tick)
				TabA => Lazy.versioned(model.tab_a, render_summary)
				TabB => Lazy.versioned(model.tab_b, render_summary)
			},
		],
	)

subscriptions : Model -> List(Sub(Msg))
subscriptions = |_| []
