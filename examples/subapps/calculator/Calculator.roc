## Second sub-app with an explicit crash trigger to verify fault isolation.
import api.Protocol
import html.Attribute exposing [attribute, on_click]
import html.Html exposing [button, div, h2, p, text]

Calculator := [].{
	Model : { workspace : Str, theme : Protocol.Theme, total : I64 }

	Msg : [Add(I64), TriggerCrash]

	init : Protocol.Boot -> (Model, List(Protocol.Outbound))
	init = |{ workspace, theme }| (
		{ workspace, theme, total: 0 },
		[StatusChanged("Calculator: 0")],
	)

	update : Model, Msg -> (Model, List(Protocol.Outbound))
	update = |model, msg|
		match msg {
			Add(delta) => {
				total = model.total + delta
				({ ..model, total }, [StatusChanged("Calculator: ${total.to_str()}")])
			}
			TriggerCrash => crash "simulated sub-app fault"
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
			[attribute("data-subapp", "calculator"), attribute("data-theme", theme_name)],
			[
				h2([], [text("Calculator (${model.workspace}, ${theme_name})")]),
				p([attribute("data-testid", "calc-total")], [text("Total: ${model.total.to_str()}")]),
				button([on_click(Add(10))], [text("+10")]),
				button([on_click(TriggerCrash)], [text("Simulate crash")]),
			],
		)
	}
}
