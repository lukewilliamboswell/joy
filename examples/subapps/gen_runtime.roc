#!/usr/bin/env roc
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	runtime: "../../tools/runtime/main.roc",
}

import pf.Path
import pf.Stdout
import runtime.JoyRuntime

main! = |_| {
	core = Path.utf8("www/runtime.js").read_utf8!()?
	features = Path.utf8("www/features").list!()?
		.keep_if(|entry| Path.display(entry).ends_with(".js"))
		.map_try!(|entry| entry.read_utf8!())?
	wasms = ["build/subapps/shell.wasm", "build/subapps/notes.wasm", "build/subapps/calculator.wasm"]
		.map_try!(|p| Path.utf8(p).read_bytes!())?
	generated = JoyRuntime.generate_all({ core, features, custom: [], wasms })?
	Path.utf8("build/subapps/runtime.generated.mjs").write_utf8!(generated.runtime)?
	Stdout.line!("Wrote build/subapps/runtime.generated.mjs (${generated.runtime.count_utf8_bytes().to_str()} bytes)")
}
