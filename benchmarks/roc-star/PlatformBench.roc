import star.Bench
import joy_platform.Wire
import joy_platform.WebCrypto
import joy_platform.Http
import joy_platform.Effect
import joy_platform.Sub
import joy_platform.Keyboard

PlatformBench :: [].{
	workloads = [
		wire_write_u16s,
		wire_read_u16s,
		wire_write_bytes,
		wire_write_str,
		wire_write_scalars,
		wire_read_scalars,
		webcrypto_to_hex,
		http_request_head,
		effect_map_all,
		sub_map_all,
		keyboard_listen_keys,
	]
}

wire_write_u16s = Bench.workload({
	name: "platform-wire-write-u16s",
	cases: [250, 500, 1000, 2000, 4000, 8000],
	setup: make_u16s,
	run: |vals| Wire.writer({}).u16s(vals).done(),
	max_growth: NLogN,
})

wire_read_u16s = Bench.workload({
	name: "platform-wire-read-u16s",
	cases: [250, 500, 1000, 2000, 4000, 8000],
	setup: |n| Wire.writer({}).u16s(make_u16s(n)).done(),
	run: |bytes| Wire.reader(bytes).u16s(),
	max_growth: NLogN,
})

wire_write_bytes = Bench.workload({
	name: "platform-wire-write-bytes",
	cases: [2048, 4096, 8192, 16384, 32768, 65536],
	setup: |n| List.repeat(42, n),
	run: |bytes| Wire.writer({}).bytes(bytes).done(),
	max_growth: NLogN,
})

wire_write_str = Bench.workload({
	name: "platform-wire-write-str",
	cases: [2048, 4096, 8192, 16384, 32768, 65536],
	setup: |n| Str.repeat("a", n),
	run: |text| Wire.writer({}).str(text).done(),
	max_growth: NLogN,
})

wire_write_scalars = Bench.workload({
	name: "platform-wire-write-scalars",
	cases: [250, 500, 1000, 2000, 4000, 8000],
	setup: |n| n,
	run: |n| {
		var $w = Wire.writer({})
		var $i = 0
		while $i < n {
			$w = $w.u32($i.to_u32_wrap()).u64($i)
			$i = $i + 1
		}
		$w.done()
	},
	max_growth: NLogN,
})

wire_read_scalars = Bench.workload({
	name: "platform-wire-read-scalars",
	cases: [250, 500, 1000, 2000, 4000, 8000],
	setup: |n| {
		var $w = Wire.writer({})
		var $i = 0
		while $i < n {
			$w = $w.u32($i.to_u32_wrap()).u64($i)
			$i = $i + 1
		}
		{ count: n, bytes: $w.done() }
	},
	run: |{ count, bytes }| {
		var $r = Wire.reader(bytes)
		var $sum = 0
		var $i = 0
		while $i < count {
			match $r.u32() {
				Ok((a, r1)) =>
					match r1.u64() {
						Ok((b, r2)) => {
							$sum = $sum + a.to_u64() + b
							$r = r2
						}
						Err(_) => {
							$i = count
						}
					}
				Err(_) => {
					$i = count
				}
			}
			$i = $i + 1
		}
		$sum
	},
	max_growth: NLogN,
})

webcrypto_to_hex = Bench.workload({
	name: "platform-webcrypto-to-hex",
	cases: [128, 256, 512, 1024, 2048, 4096],
	setup: |n| {
		var $bytes = List.with_capacity(n)
		var $i = 0
		while $i < n {
			$bytes = $bytes.append(($i % 256).to_u8_wrap())
			$i = $i + 1
		}
		$bytes
	},
	run: |bytes| WebCrypto.to_hex(bytes),
	max_growth: NLogN,
})

http_request_head = Bench.workload({
	name: "platform-http-request-head",
	cases: [64, 128, 256, 512, 1024],
	setup: |n| {
		var $headers = List.with_capacity(n)
		var $i = 0
		while $i < n {
			$headers = $headers.append({ name: "X-Header-${$i.to_str()}", value: "value-${$i.to_str()}" })
			$i = $i + 1
		}
		{ ..Http.default_request, headers: $headers, uri: "/api/items" }
	},
	run: |req| Effect.identity(Http.request(req, |r| r)).args,
	max_growth: NLogN,
})

effect_map_all = Bench.workload({
	name: "platform-effect-map-all",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| {
		fx = Effect.call("app/test/ping", [1, 2, 3], |_reply| 1.U64)
		List.repeat(fx, n)
	},
	run: |fxs| Effect.map_all(fxs, |x| x + 1),
	max_growth: NLogN,
})

sub_map_all = Bench.workload({
	name: "platform-sub-map-all",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| {
		s = Sub.listen("app/test/tick", [1], |_reply| 1.U64)
		List.repeat(s, n)
	},
	run: |subs| Sub.map_all(subs, |x| x + 1),
	max_growth: NLogN,
})

keyboard_listen_keys = Bench.workload({
	name: "platform-keyboard-listen-keys",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| {
		var $keys = List.with_capacity(n)
		var $i = 0
		while $i < n {
			$keys = $keys.append("Key${$i.to_str()}")
			$i = $i + 1
		}
		$keys
	},
	run: |keys| Sub.identity(Keyboard.on_down_keys(keys, |ev| ev)).args,
	max_growth: NLogN,
})

make_u16s : U64 -> List(U16)
make_u16s = |n| {
	var $out = List.with_capacity(n)
	var $i = 0
	while $i < n {
		$out = $out.append(($i % 65536).to_u16_wrap())
		$i = $i + 1
	}
	$out
}
