import star.Bench
import joy_runtime.JoyRuntime

RuntimeBench :: [].{
	workloads = [
		data_bytes_many_segments,
		ids_in_markers,
		ids_in_angle_brackets,
		used_ids,
		texts_in,
		generate_all,
		sections,
		hot,
		shipping,
	]
}

## Extract bytes from a synthetic wasm with `n` 64-byte data segments.
data_bytes_many_segments = Bench.workload({
	name: "runtime-data-bytes-many-segments",
	cases: [64, 128, 256, 512, 1024, 2048],
	setup: |n| make_wasm_segments(n, 64),
	run: |wasm| JoyRuntime.data_bytes(wasm),
	max_growth: NLogN,
})

## Find `n` distinct `<joy-effect ...>` markers in a wasm data section.
ids_in_markers = Bench.workload({
	name: "runtime-ids-in-markers",
	cases: [64, 128, 256, 512, 1024],
	setup: |n| make_wasm_with_markers(n, 16),
	run: |wasm| JoyRuntime.ids_in(wasm),
	max_growth: NLogN,
})

## Scan `n` bytes dominated by `<` characters with only a handful of markers.
ids_in_angle_brackets = Bench.workload({
	name: "runtime-ids-in-angle-brackets",
	cases: [4096, 8192, 16384, 32768, 65536],
	setup: |n| make_wasm_angle_brackets(n),
	run: |wasm| JoyRuntime.ids_in(wasm),
	max_growth: NLogN,
})

## Filter `n` candidate ids against `n` markers embedded in a wasm.
used_ids = Bench.workload({
	name: "runtime-used-ids",
	cases: [64, 128, 256, 512, 1024],
	setup: |n| ({ wasm: make_wasm_with_markers(n, 0), ids: make_effect_ids(n) }),
	run: |{ wasm, ids }| JoyRuntime.used_ids(wasm, ids),
	max_growth: NLogN,
})

## Search for `n` plain-text ids across a wasm containing all `n` markers.
texts_in = Bench.workload({
	name: "runtime-texts-in",
	cases: [64, 128, 256, 512, 1024],
	setup: |n| ({ wasm: make_wasm_with_markers(n, 0), ids: make_effect_ids(n) }),
	run: |{ wasm, ids }| JoyRuntime.texts_in(wasm, ids),
	max_growth: NLogN,
})

## Assemble runtime + custom effects across `n` custom effect sections and 4 wasms.
generate_all = Bench.workload({
	name: "runtime-generate-all",
	cases: [16, 32, 64, 128, 256],
	setup: |n| {
		custom = [make_custom_js(n)]
		wasm = make_wasm_with_custom_markers(n)
		{ core: "// core\nfunction start() {}\n", features: [], custom, wasms: [wasm, wasm, wasm, wasm] }
	},
	run: |input| JoyRuntime.generate_all(input),
	max_growth: NLogN,
})

## Parse a feature file with `n` sections.
sections = Bench.workload({
	name: "runtime-sections",
	cases: [64, 128, 256, 512, 1024],
	setup: |n| make_custom_js(n),
	run: |src| JoyRuntime.sections(src),
	max_growth: NLogN,
})

## Inject hot-reload seams into a runtime script of `n` lines.
hot = Bench.workload({
	name: "runtime-hot",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| {
		body = make_js_lines(n)
		runtime = "${body}\n// hot:runtime\n${body}\n// hot:mount\n${body}\n"
		seams = "//// runtime\nconst r = 1;\n//// mount\nconst m = 1;\n//// module\nexport const h = 1;\n"
		{ runtime, seams }
	},
	run: |input| JoyRuntime.hot(input),
	max_growth: NLogN,
})

## Strip comments and blank/indented whitespace from `n` lines of JS.
shipping = Bench.workload({
	name: "runtime-shipping",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| make_js_lines(n),
	run: |js| JoyRuntime.shipping(js),
	max_growth: NLogN,
})

encode_leb : U64 -> List(U8)
encode_leb = |value| {
	var $v = value
	var $out = []
	var $done = Bool.False
	while !$done {
		byte = ($v % 128).to_u8_wrap()
		$v = $v // 128
		if $v == 0 {
			$out = $out.append(byte)
			$done = Bool.True
		} else {
			$out = $out.append(byte + 128)
		}
	}
	$out
}

wrap_wasm_data : List(List(U8)) -> List(U8)
wrap_wasm_data = |segs| {
	var $body = encode_leb(segs.len())
	for seg in segs {
		# Passive segment (flag 1), length, bytes.
		$body = $body.append(1).concat(encode_leb(seg.len())).concat(seg)
	}
	# Header + data section id (11) + section length + body.
	[0, 97, 115, 109, 1, 0, 0, 0, 11]
		.concat(encode_leb($body.len()))
		.concat($body)
}

make_wasm_segments : U64, U64 -> List(U8)
make_wasm_segments = |count, seg_len| {
	chunk = List.repeat('a', seg_len)
	segs = List.repeat(chunk, count)
	wrap_wasm_data(segs)
}

make_effect_ids : U64 -> List(Str)
make_effect_ids = |count| {
	var $ids = List.with_capacity(count)
	var $i = 0
	while $i < count {
		$ids = $ids.append("app/effect/item_${$i.to_str()}")
		$i = $i + 1
	}
	$ids
}

make_wasm_with_markers : U64, U64 -> List(U8)
make_wasm_with_markers = |count, padding| {
	pad = Str.repeat("<", padding)
	var $parts = List.with_capacity(count)
	var $i = 0
	while $i < count {
		$parts = $parts.append("${pad}<joy-effect app/effect/item_${$i.to_str()}>")
		$i = $i + 1
	}
	wrap_wasm_data([Str.to_utf8(Str.join_with($parts, "\n"))])
}

make_wasm_angle_brackets : U64 -> List(U8)
make_wasm_angle_brackets = |len| {
	prefix = Str.to_utf8("<joy-effect app/effect/first>")
	suffix = Str.to_utf8("<joy-listen app/sub/last>")
	bytes = prefix.concat(List.repeat('<', len)).concat(suffix)
	wrap_wasm_data([bytes])
}

make_custom_js : U64 -> Str
make_custom_js = |count| {
	var $parts = List.with_capacity(count * 2)
	var $i = 0
	while $i < count {
		helper = "helper_${$i.to_str()}"
		prev = if $i == 0 { "" } else { " needs helper_${($i - 1).to_str()}" }
		$parts = $parts.append("//// helper ${helper}${prev}\nconst h${$i.to_str()} = ${$i.to_str()};\n")
		$parts = $parts.append("//// effect app/custom/e_${$i.to_str()} needs ${helper}\ndefineEffect('app/custom/e_${$i.to_str()}', () => h${$i.to_str()});\n")
		$i = $i + 1
	}
	Str.join_with($parts, "")
}

make_wasm_with_custom_markers : U64 -> List(U8)
make_wasm_with_custom_markers = |count| {
	var $parts = List.with_capacity(count)
	var $i = 0
	while $i < count {
		$parts = $parts.append("<joy-effect app/custom/e_${$i.to_str()}>")
		$i = $i + 1
	}
	wrap_wasm_data([Str.to_utf8(Str.join_with($parts, " "))])
}

make_js_lines : U64 -> Str
make_js_lines = |count| {
	var $lines = List.with_capacity(count)
	var $i = 0
	while $i < count {
		if $i % 5 == 0 {
			$lines = $lines.append("  // comment line ${$i.to_str()}")
		} else if $i % 5 == 4 {
			$lines = $lines.append("   ")
		} else {
			$lines = $lines.append("  const v_${$i.to_str()} = ${$i.to_str()};")
		}
		$i = $i + 1
	}
	Str.join_with($lines, "\n")
}
