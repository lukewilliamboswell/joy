import pf.Cmd
import pf.OsStr
import pf.Stderr
import pf.Stdout
import weaver.Cli
import weaver.Opt
import weaver.SubCmd
import Build
import Project

## `./joy test`: discover and run `roc test` on the project's client modules
## (`client/**/*.roc`) and test files (`*_test.roc`).
Test :: [].{
	Options : { verbose : Bool }

	## `./joy test` as a weaver subcommand, which also writes its --help.
	command : (Test.Options -> command) -> SubCmd.SubcommandParserConfig(command)
	command = |wrap|
		SubCmd.finish(
			Cli.map(
				Opt.flag({ short: "v", long: "verbose", help: "Pass --verbose to roc test." }),
				|verbose| { verbose: verbose },
			),
			{
				name: "test",
				description: "Run roc test on project client/**/*.roc and *_test.roc files. Arguments after -- go to roc test.",
				mapper: wrap,
			},
		)

	## Run `roc test` on every discovered file, with `roc` forwarded as is.
	run! : Test.Options, List(Str) => Try({}, _)
	run! = |options, roc| {
		Build.need_roc!()?
		files = Test.select_files(Project.project_roc_files!()?)
		if files.is_empty() {
			return Stdout.line!("No test files found under client/ or matching *_test.roc.")
		}
		base_args = ["test"].concat(if (options.verbose) ["--verbose"] else []).concat(roc)
		var $failed = []
		for file in files {
			Stdout.line!("Testing ${file}")?
			output =
				Cmd.new(OsStr.from_str("roc"))
					.args(base_args.append(file).map(OsStr.from_str))
					.run!()?
			stdout = Str.from_utf8_lossy(output.stdout_bytes).trim()
			stderr = Str.from_utf8_lossy(output.stderr_bytes).trim()
			if output.status == Exited(0) {
				if !stdout.is_empty() {
					Stdout.line!(stdout)?
				}
				if !stderr.is_empty() {
					Stderr.line!(stderr)?
				}
			} else {
				if !stdout.is_empty() {
					Stderr.line!(stdout)?
				}
				if !stderr.is_empty() {
					Stderr.line!(stderr)?
				}
				$failed = $failed.append(file)
			}
		}
		failed = $failed
		count = files.len().to_str()
		if failed.is_empty() {
			Stdout.line!("All ${count} test file${plural(files.len())} passed.")
		} else {
			Build.fail!("${failed.len().to_str()} of ${count} test file${plural(files.len())} failed: ${Str.join_with(failed, ", ")}")
		}
	}

	## Keep `client/**/*.roc` and `*_test.roc` files, sorted in byte order.
	select_files : List(Str) -> List(Str)
	select_files = |files|
		files
			.keep_if(|file| file.starts_with("client/") or file.ends_with("_test.roc"))
			.sort_with(Project.order)
}

plural : U64 -> Str
plural = |count| if (count == 1) "" else "s"

expect Test.select_files(["server/main.roc", "client/app.roc", "client/lib/math.roc", "shared/util_test.roc", "shared/util.roc"]) == ["client/app.roc", "client/lib/math.roc", "shared/util_test.roc"]
expect Test.select_files(["server/main.roc", "tools/helper.roc"]) == []
expect Test.select_files(["b_test.roc", "a_test.roc"]) == ["a_test.roc", "b_test.roc"]
