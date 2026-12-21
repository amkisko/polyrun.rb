# Release measurements

Measure the actual archives before approving a release. The main gem has separate Ruby and Java measurements. The legacy gem has its own Ruby history. The files in this directory stay outside the gems.

## Prepare a version

Run the command for the package you intend to release. Use a fresh output directory to keep the previous candidate available.

```sh
ruby usr/bin/release.rb --build-only --record-metrics --output tmp/candidate
ruby usr/bin/release_legacy.rb --build-only --record-metrics --output tmp/legacy-candidate
```

Omit `--record-metrics` for an ordinary build or a CI check. Both modes print the comparison and enforce [the limits](limits.json). Only an explicit recording writes a version file under `benchmarks/releases/<gem>/<version>.json`. Review it with the version change. Keep the measured archives for publication and retry. A record describes a candidate until publication is confirmed.

A second recording of identical archives keeps the original sample. If an unpublished candidate changes, inspect the difference, move its old JSON outside the history directory and record again. Never replace a published version's record. Keep the history and limits in version control.

## Read the comparison

The comparison uses the greatest recorded version below the candidate according to `Gem::Version`. The current version cannot serve as its own baseline. Each platform compares with the same platform in the earlier release.

- `bytes` is the length of the complete .gem archive. CI and publication stop if any archive exceeds 262144 bytes (256 KiB) or grows by more than 10 percent. A first version still has the absolute limit. The check uses integer arithmetic before rounding the displayed percentages.
- `payload_bytes` sums regular file lengths in the archive. It excludes tar headers, installation output and any native extension compiled on the recipient's machine.
- `files` counts regular files, including empty and binary files. Invalid UTF-8 or a NUL byte marks a file as binary. Binary files contribute to both byte counts and the file count.
- `lines` counts LF characters in text, including blank lines, plus one for a final unterminated line. It includes code, comments, documentation and other text.
- `words` counts runs of Unicode letters after lowercasing. Digits and underscores separate words. `unique_words` counts distinct words. The 15 most frequent words appear in descending count order, with alphabetical ties. A word gets a change count only if it appears in both lists.
- Numeric differences use the previous value as the denominator. A zero denominator displays `n/a`. Only archive bytes determine the size limits.
- `build.wall_seconds` measures wall time with the monotonic clock for the whole build, including the builder's archive checks and excluding the text analysis. Both main variants share one build time. Existing archives have no observed build time. Context timestamps describe this measurement run.

When a limit fails, inspect the package file list and compare the payload and archive changes. Check for generated reports, fixtures, caches or vendored files added accidentally. If the increase is intentional, review the limits and the new record with the change. Do not edit historical counts to make the comparison pass.

## Publish the measured files

The normal release path and `--artifacts DIR` remeasure both the content and SHA-256 before asking for confirmation. A missing or mismatched version record stops publication. Use `--artifacts` with the retained directory when rebuilding changes the bytes, including when a different RubyGems version packages the same files. Do not rebuild over the retained directory. A successful measurement does not establish that the package was uploaded.

The historical samples for Polyrun 3.2.0 through 3.3.0 and Legacy 0.1.0 through 0.2.0 were measured from archives with matching RubyGems digests. Their build times are unknown.
