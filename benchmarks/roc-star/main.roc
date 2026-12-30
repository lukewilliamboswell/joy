app [target] {
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.12.1/CjMze4KByNnYZDSbv1N3NyGWAbbuMA4mJExQ7mLUuLQ9.tar.zst",
	joy_runtime: "../../tools/runtime/main.roc",
	joy_platform: "../../platform/bench_package.roc",
	joy_cli: "../../cli/bench_package.roc",
	joy_guide: "../../guide/bench_package.roc",
}

import star.Star
import RuntimeBench
import PlatformBench
import CliBench
import GuideBench

target = Star.suite(
	RuntimeBench.workloads
		.concat(PlatformBench.workloads)
		.concat(CliBench.workloads)
		.concat(GuideBench.workloads),
)
