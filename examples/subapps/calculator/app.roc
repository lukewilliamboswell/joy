app [decode_boot, decode_inbound, encode_outbound, init, on_inbound, protocol, subscriptions, update, view] {
	api: "../api/main.roc",
	calc: "main.roc",
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	pf: platform "../../../subapp/main.roc",
}

import api.Protocol
import calc.Calculator

protocol = Protocol.version

decode_boot = Protocol.decode_boot

decode_inbound = Protocol.decode_inbound

encode_outbound = Protocol.encode_outbound

init = |boot| {
	(model, out) = Calculator.init(boot)
	(model, [], out)
}

update = |model, msg| {
	(next, out) = Calculator.update(model, msg)
	(next, [], out)
}

on_inbound = |model, inbound| {
	(next, out) = Calculator.on_inbound(model, inbound)
	(next, [], out)
}

view = Calculator.view

subscriptions = |_| []
