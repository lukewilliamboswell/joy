## Negative control: compiled with an older protocol version so the shell's
## mount handshake must reject it with ProtocolMismatch.
app [decode_boot, decode_inbound, encode_outbound, init, on_inbound, protocol, subscriptions, update, view] {
	api: "../api/main.roc",
	html: "https://github.com/lukewilliamboswell/joy-html/releases/download/0.19.0-rc.1/2w5J5zFS5gXw4qomjVkW8fb89HFgDXvFhh8yxEucYzzR.tar.zst",
	pf: platform "../../../subapp/main.roc",
}

import api.Protocol
import html.Html

protocol = "subapps-demo-v0"

decode_boot = Protocol.decode_boot

decode_inbound = Protocol.decode_inbound

encode_outbound = Protocol.encode_outbound

init = |_| ({}, [], [])

update = |model, _| (model, [], [])

on_inbound = |model, _| (model, [], [])

view = |_| Html.text("stale")

subscriptions = |_| []
