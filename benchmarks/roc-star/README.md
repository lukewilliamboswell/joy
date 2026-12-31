# Scaling benchmarks (`roc-star`)

Scaling and allocation benchmarks for Joy's pure Roc modules across:

- `tools/runtime/JoyRuntime.roc` (`RuntimeBench.roc`)
- `platform/` (`PlatformBench.roc`: `Wire`, `WebCrypto`, `Http`, `Effect`, `Sub`, `Keyboard`)
- `cli/` (`CliBench.roc`: `JsonText`, `Reference`, `Stylesheet`, `HtmlPage`, `Script`)
- `guide/` (`GuideBench.roc`: `Highlight`)

These sit alongside `benchmarks/jsframework/`, which measures end-to-end browser DOM work.
`roc-star` measures retired CPU instructions (where PMU counters are available), wall time,
exact allocations, requested bytes, peak live bytes, and growth exponents.

## Run

```sh
cd benchmarks/roc-star
roc build --debug main.roc --output=joy-bench
./joy-bench bench --list
./joy-bench bench --agent
```

Run a single benchmark:

```sh
./joy-bench bench cli-reference-broken --agent
```

Open an interactive flame graph and scaling report:

```sh
./joy-bench bench --serve
```

## Notes

- Build with `--debug` and without `--fuzz` so timings and instruction counts reflect real code
  and DWARF debug info attributes samples to source lines.
- On macOS, rebuild to a fresh output path (or remove the old binary before rebuilding) so the OS
  kernel does not kill a binary replaced in place.
- Each workload declares `max_growth: NLogN`, so `bench` exits with status `1` if any workload
  grows faster than `n log n`.
