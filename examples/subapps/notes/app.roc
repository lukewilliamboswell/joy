app [decode_boot, decode_inbound, encode_outbound, init, on_inbound, protocol, subscriptions, update, view] {
	api: "../api/main.roc",
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	notes: "main.roc",
	pf: platform "../../../subapp/main.roc",
}

import api.Protocol
import notes.Notes

protocol = Protocol.version

decode_boot = Protocol.decode_boot

decode_inbound = Protocol.decode_inbound

encode_outbound = Protocol.encode_outbound

init = |boot| {
	(model, out) = Notes.init(boot)
	(model, [], out)
}

update = |model, msg| {
	(next, out) = Notes.update(model, msg)
	(next, [], out)
}

on_inbound = |model, inbound| {
	(next, out) = Notes.on_inbound(model, inbound)
	(next, [], out)
}

view = Notes.view

subscriptions = |_| []
