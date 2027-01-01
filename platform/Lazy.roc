## Prepare a mapped component once, then render it with the inputs that
## change. The result is a function you can bind at module scope.
##
## ```roc
## counter : U32 -> Html(Msg)
## counter = Lazy.map(|msg| CounterMsg(msg), Counter.view)
##
## view = |model| counter(model.value)
## ```
##
## With specialization off, passing a mapper to `Html.lazy_map` inside
## `view` can allocate a fresh function wrapper even for a named mapper.
## The browser compares the captured references when deciding whether to
## skip a lazy region. A top-level binding keeps those references stable.
## For a mapper with captures, prepare it when its dependencies change
## and keep the resulting function in the model.
import html.Html
import Versioned

Lazy := [].{

	## Render a `Versioned` value with thunk-dropping memoization: skips in O(1)
	## when `(id, rev)` is unchanged and drops the thunk immediately after
	## render so `Versioned.update` preserves refcount-1 in-place mutation.
	versioned : Versioned(a), (a -> Html(msg)) -> Html(msg)
	versioned = |v, render| Html.memo(v.id(), v.rev(), || render(v.value()))

	## Like [Lazy.versioned], mapping the child's messages to the parent's `msg`.
	versioned_map : (child -> msg), Versioned(a), (a -> Html(child)) -> Html(msg)
	versioned_map = |to_msg, v, render| Html.memo(v.id(), v.rev(), || Html.map(render(v.value()), to_msg))

	## Prepare a lazy child view with one input and map its messages to the parent.
	map : (child -> msg), (a -> Html(child)) -> (a -> Html(msg))
	map = |to_msg, view| |a| Html.lazy_map(to_msg, view, a)

	## Prepare a lazy child view with 2 inputs and map its messages to the parent.
	map2 : (child -> msg), (a, b -> Html(child)) -> (a, b -> Html(msg))
	map2 = |to_msg, view| |a, b| Html.lazy_map2(to_msg, view, a, b)

	## Prepare a lazy child view with 3 inputs and map its messages to the parent.
	map3 : (child -> msg), (a, b, c -> Html(child)) -> (a, b, c -> Html(msg))
	map3 = |to_msg, view| |a, b, c| Html.lazy_map3(to_msg, view, a, b, c)

	## Prepare a lazy child view with 4 inputs and map its messages to the parent.
	map4 : (child -> msg), (a, b, c, d -> Html(child)) -> (a, b, c, d -> Html(msg))
	map4 = |to_msg, view| |a, b, c, d| Html.lazy_map4(to_msg, view, a, b, c, d)

	## Prepare a lazy child view with 5 inputs and map its messages to the parent.
	map5 : (child -> msg), (a, b, c, d, e -> Html(child)) -> (a, b, c, d, e -> Html(msg))
	map5 = |to_msg, view| |a, b, c, d, e| Html.lazy_map5(to_msg, view, a, b, c, d, e)

	## Prepare a lazy child view with 6 inputs and map its messages to the parent.
	map6 : (child -> msg), (a, b, c, d, e, f -> Html(child)) -> (a, b, c, d, e, f -> Html(msg))
	map6 = |to_msg, view| |a, b, c, d, e, f| Html.lazy_map6(to_msg, view, a, b, c, d, e, f)

	## Prepare a lazy child view with 7 inputs and map its messages to the parent.
	map7 : (child -> msg), (a, b, c, d, e, f, g -> Html(child)) -> (a, b, c, d, e, f, g -> Html(msg))
	map7 = |to_msg, view| |a, b, c, d, e, f, g| Html.lazy_map7(to_msg, view, a, b, c, d, e, f, g)

	## Prepare a lazy child view with 8 inputs and map its messages to the parent.
	map8 : (child -> msg), (a, b, c, d, e, f, g, h -> Html(child)) -> (a, b, c, d, e, f, g, h -> Html(msg))
	map8 = |to_msg, view| |a, b, c, d, e, f, g, h| Html.lazy_map8(to_msg, view, a, b, c, d, e, f, g, h)

}
