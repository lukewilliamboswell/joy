import star.Bench
import joy_guide.Highlight

GuideBench :: [].{
	workloads = [
		highlight_roc,
		highlight_js,
		highlight_sh,
	]
}

highlight_roc = Bench.workload({
	name: "guide-highlight-roc",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| {
		var $lines = List.with_capacity(n)
		var $i = 0
		while $i < n {
			s = $i.to_str()
			$lines = $lines.append("item_${s} = |model| match model.count { 0 => \"zero\" _ => model.name }")
			$i = $i + 1
		}
		Str.join_with($lines, "\n")
	},
	run: |src| Highlight.source(Roc, src),
	max_growth: NLogN,
})

highlight_js = Bench.workload({
	name: "guide-highlight-js",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| {
		var $lines = List.with_capacity(n)
		var $i = 0
		while $i < n {
			s = $i.to_str()
			$lines = $lines.append("const x_${s} = ${s}; // line comment ${s}")
			$i = $i + 1
		}
		Str.join_with($lines, "\n")
	},
	run: |src| Highlight.source(Js, src),
	max_growth: NLogN,
})

highlight_sh = Bench.workload({
	name: "guide-highlight-sh",
	cases: [100, 200, 400, 800, 1600],
	setup: |n| {
		var $lines = List.with_capacity(n)
		var $i = 0
		while $i < n {
			s = $i.to_str()
			$lines = $lines.append("echo item_${s} # shell comment ${s}")
			$i = $i + 1
		}
		Str.join_with($lines, "\n")
	},
	run: |src| Highlight.source(Sh, src),
	max_growth: NLogN,
})
