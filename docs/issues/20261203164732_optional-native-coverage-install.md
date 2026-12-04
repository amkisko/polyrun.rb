# Optional native coverage merge on installation

## Participants

- Andrei Makarov

## Decisions

- If the native coverage extension fails to compile or link, finish installation with Ruby coverage merge and record the fallback in the extension build log. A failure to install a successfully built extension still fails installation. Maintainer and release builds must compile and load the native extension.
- Keep the Ruby and Java package variants, the Ruby version range, and existing benchmark ceilings.

## Effects

- Install boundary, high severity, high confidence: Polyrun 3.2.0 failed to install with the default Xcode toolchain and MacOSX 27.2 SDK on arm64 macOS 27.2.1. The linker rejected an architecture in the system stub libraries. On the same host, selecting Command Line Tools with either SDK 27.2 or SDK 26.5 built and loaded the accelerator. The SDK version alone does not determine the result. For 3.2.0, select Command Line Tools in `DEVELOPER_DIR`; if needed, set `SDKROOT` to the installed `MacOSX26.sdk` in that toolchain before rerunning `gem install` or `bundle update`.
- Installer verification, high confidence: the new package installed and merged correctly with the same default toolchain failure. Separate installed-gem specs reproduced compiler failure in RubyGems and linker failure in Bundler before the fix. Both pass after it. A healthy toolchain uses the accelerator, and a forced failure to copy the compiled artifact still fails installation.
- Measurement, medium severity, high confidence: the harness failed on JSON 3.1.0, included its own resource sampling in the CPU and allocation intervals, and could pass a gate with missing data or fewer than three samples. Red/green specs cover the three defects. Corrected CPU and allocation samples exclude resource sampling; RSS remains a whole-process measurement.
- Merge hot path, medium severity, high confidence: integer conversion and repeated branch key construction were measurable costs in the Ruby fallback. The integer fast path preserves arbitrary-precision sums and the existing handling of missing, ignored, and convertible hits. Branch sorting reuses computed keys. The command-line installer is the affected user surface: checked exit status, fallback copy in the verbose build log, and successful use after both native and fallback installs. No graphical surface changed. The new diagnostic adds no user or device identifier and the trials used local fixtures, without network transfer. CPU is the energy proxy.

### Pressure trials

The local trial commands were `bundle exec ruby tmp/coverage-pressure-trials.rb` and `bundle exec ruby tmp/coverage-pressure-trials.rb prove`. Five fresh processes per backend and load, one warmup merge per process, alternating comparison order. The load axis was 5, 15, and 30 fragments of 110 files by 180 lines with branch records. Synthetic stage targets of 2, 6, and 12 ms passed calibration and were separate from the approximately 20 ms aggregate. The initial L1 envelope used median times 1.15; the local trial wall limit was tightened to 90% of the Ruby baseline median. See `benchmarks/coverage-fallback-episode.json` for raw samples, the five local ceilings, and all ten decisions.

Only the integer fast path and sorted branch key reuse passed the performance and contract checks with an improvement above the trial threshold. Array construction, dispatch removal, integer conversion inline, hash merge, sorting key-value pairs, inlined missing-value checks, a single-key fast path, and metadata copy changes were rolled back.

At 30 fragments the final Ruby merge median was 65.4 ms wall and 65.4 ms CPU, from 184.0 ms and 183.9 ms. Allocations changed from 72,328 to 66,168. Median peak RSS changed from 48.5 MB to 49.3 MB; the sample ranges overlap. The native backend took 29.8 ms wall at this load. Every backend produced the same coverage digest for each load. Final Ruby samples passed the local trial ceilings and the separate native workload passed its existing gate. No production ceiling was written.

Three `gem build polyrun.gemspec --output <archive>` samples per revision measured 200,704 bytes before and 201,216 bytes after. Those are compressed artifact bytes, not installed disk use. The median wall times were 170 and 164 ms; the ranges overlap.

### Validation

- `bundle exec rspec` with Command Line Tools selected and `POLYRUN_TEST_NATIVE_INSTALL=1` exited 0. `bundle exec polyrun parallel-rspec --workers 5 --merge-failures` with the same settings, `POLYRUN_WORKER_OUTPUT_ROUTING=1`, and `POLYRUN_WORKER_OUTPUT_PREFIX=0` completed five workers and exited 0.
- `bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/polyrun/coverage/merge_spec.rb spec/polyrun/coverage/merge_native_spec.rb spec/polyrun/coverage/merge_native_html_spec.rb spec/polyrun/coverage/native_integer_contract_spec.rb spec/polyrun/benchmark` with the native install tests enabled: 51 examples, zero failures.
- `make native-extension` and `make smoke-engine` exited 0 with Command Line Tools selected. `ruby usr/scripts/smoke_polyrun_engine.rb tmp/release` with `POLYRUN_ENGINE_RUBY` set to the local JRuby 10.1.3.0 executable selected the Java package and passed. Isolated native and forced fallback gem installs and merge probes also passed on MRI 3.4.13.
- `SCENARIO=gate MERGE_FILES=60 MERGE_LINES=80 MERGE_FRAGMENTS=10 SAMPLES=3 bundle exec ruby benchmarks/cooker.rb`: no failed series.
- `bundle exec rbs -I sig validate` and `git diff --check` exited 0. `XDG_CACHE_HOME="$PWD/tmp" make lint` remains red on the existing length violation in `usr/lib/release_version_check.rb`. Explicit RuboCop checks of the edited Ruby files found no new offenses; the four existing diagnostics in `benchmarks/cooker.rb` were reproduced on the unchanged revision.
