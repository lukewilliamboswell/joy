import star.Bench
import joy_cli.JsonText
import joy_cli.Reference
import joy_cli.Stylesheet
import joy_cli.HtmlPage
import joy_cli.Script

CliBench :: [].{
	workloads = [
		json_string_plain,
		json_string_escaped,
		reference_apply,
		reference_broken,
		stylesheet_references,
		stylesheet_rewrite,
		htmlpage_rewrite,
		htmlpage_unrewritten,
		script_imported,
	]
}

json_string_plain = Bench.workload({
	name: "cli-json-string-plain",
	cases: [1000, 2000, 4000, 8000, 16000],
	setup: |n| Str.repeat("abcdefghij", n // 10),
	run: |text| JsonText.string(text),
	max_growth: NLogN,
})

json_string_escaped = Bench.workload({
	name: "cli-json-string-escaped",
	cases: [250, 500, 1000, 2000, 4000],
	setup: |n| Str.repeat("\"\\\n\r\t\u(0007)abc", n // 9),
	run: |text| JsonText.string(text),
	max_growth: NLogN,
})

reference_apply = Bench.workload({
	name: "cli-reference-apply",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| {
		chunk = "0123456789abcdef"
		bytes = Str.to_utf8(Str.repeat(chunk, n))
		var $edits = List.with_capacity(n)
		var $i = 0
		while $i < n {
			start = $i * 16 + 4
			$edits = $edits.append({ start, end: start + 4, text: "REPLACED_${$i.to_str()}" })
			$i = $i + 1
		}
		{ bytes, edits: $edits }
	},
	run: |{ bytes, edits }| Reference.apply(bytes, edits),
	max_growth: NLogN,
})

reference_broken = Bench.workload({
	name: "cli-reference-broken",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| {
		var $names = List.with_capacity(n)
		var $kept = List.with_capacity(n)
		var $hashed = List.with_capacity(n)
		var $i = 0
		while $i < n {
			$names = $names.append("assets/img_${$i.to_str()}.png")
			$kept = $kept.append("assets/kept_${$i.to_str()}.png")
			$hashed = $hashed.append("assets/img_${$i.to_str()}.png")
			$i = $i + 1
		}
		{ names: $names, kept: $kept, hashed: $hashed }
	},
	run: |{ names, kept, hashed }| Reference.broken(names, "index.html", "/", { kept, hashed }),
	max_growth: NLogN,
})

stylesheet_references = Bench.workload({
	name: "cli-stylesheet-references",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| make_css(n),
	run: |css| Stylesheet.references(css, "assets/style.css", "/"),
	max_growth: NLogN,
})

stylesheet_rewrite = Bench.workload({
	name: "cli-stylesheet-rewrite",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| ({ css: make_css(n), names: make_renames(n) }),
	run: |{ css, names }| Stylesheet.rewrite(css, "assets/style.css", "/", names),
	max_growth: NLogN,
})

htmlpage_rewrite = Bench.workload({
	name: "cli-htmlpage-rewrite",
	cases: [64, 128, 256, 512, 1024],
	setup: |n| ({ html: make_html(n), renames: make_renames(n), wasms: [("main", "main.abc123.wasm")] }),
	run: |{ html, renames, wasms }| HtmlPage.rewrite(html, "index.html", "/", renames, wasms),
	max_growth: NLogN,
})

htmlpage_unrewritten = Bench.workload({
	name: "cli-htmlpage-unrewritten",
	cases: [64, 128, 256, 512, 1024],
	setup: |n| ({ html: make_html_with_script_strings(n), renames: make_renames(n) }),
	run: |{ html, renames }| HtmlPage.unrewritten(html, "index.html", "/", renames),
	max_growth: NLogN,
})

script_imported = Bench.workload({
	name: "cli-script-imported",
	cases: [200, 400, 800, 1600, 3200],
	setup: |n| make_js(n),
	run: |js| Script.imported(js),
	max_growth: NLogN,
})

make_renames : U64 -> List((Str, Str))
make_renames = |n| {
	var $out = List.with_capacity(n)
	var $i = 0
	while $i < n {
		s = $i.to_str()
		$out = $out.append(("assets/img_${s}.png", "assets/img_${s}.deadbeef.png"))
		$i = $i + 1
	}
	$out
}

make_css : U64 -> Str
make_css = |n| {
	var $parts = List.with_capacity(n)
	var $i = 0
	while $i < n {
		s = $i.to_str()
		$parts = $parts.append("/* comment ${s} */ .box_${s} { background-image: url(\"./img_${s}.png\"); color: rebeccapurple; font-family: sans-serif; }\n")
		$i = $i + 1
	}
	Str.join_with($parts, "")
}

make_html : U64 -> Str
make_html = |n| {
	var $parts = List.with_capacity(n + 3)
	$parts = $parts.append("<!doctype html><html><head><script type=\"module\" src=\"/joy.js\"></script><style>.hero { background: url(/assets/img_0.png); }</style></head><body><!-- header comment --><div data-joy-bundle=\"main\"></div>\n")
	var $i = 0
	while $i < n {
		s = $i.to_str()
		$parts = $parts.append("<section class=\"s_${s}\"><img src=\"/assets/img_${s}.png\" alt=\"img ${s}\" style=\"background:url('/assets/img_${s}.png')\"><!-- note --></section>\n")
		$i = $i + 1
	}
	$parts = $parts.append("<script>const x = '/assets/img_0.png'; const y = 'hello';</script></body></html>")
	Str.join_with($parts, "")
}

make_html_with_script_strings : U64 -> Str
make_html_with_script_strings = |n| {
	var $parts = List.with_capacity(n + 2)
	$parts = $parts.append("<!doctype html><html><body><script>\n")
	var $i = 0
	while $i < n {
		s = $i.to_str()
		$parts = $parts.append("const p_${s} = '/assets/img_${s}.png';\n")
		$i = $i + 1
	}
	$parts = $parts.append("</script></body></html>")
	Str.join_with($parts, "")
}

make_js : U64 -> Str
make_js = |n| {
	var $parts = List.with_capacity(n)
	var $i = 0
	while $i < n {
		s = $i.to_str()
		if $i % 10 == 0 {
			$parts = $parts.append("import thing_${s} from \"./mod_${s}.js\";\n")
		} else {
			$parts = $parts.append("const value_${s} = helper_${s}(alpha_${s}, beta_${s}) + gamma_${s};\n")
		}
		$i = $i + 1
	}
	Str.join_with($parts, "")
}
