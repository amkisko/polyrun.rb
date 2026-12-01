# JRuby can run a child command after a failed directory change

## Participants

Andrei Makarov

## Dependency

JRuby 10.0.8.0, pinned in the alternative-Rubies workflow. The reproduction ran on Darwin arm64 with OpenJDK 25.0.2. The workflow selects JDK 21 on Linux.

## Symptom

Both Polyrun CLIs passed the preparation directory to `Process.spawn` as `chdir`. When that directory was missing, JRuby ran the command in the caller's directory and returned the command's successful exit status.

## Evidence

Run this probe with JRuby 10.0.8.0 from a directory without a `missing-polyrun-fixture` entry.

```ruby
pid = Process.spawn({}, ["sh", "sh"], "-c", "printf unexpected",
  chdir: File.expand_path("missing-polyrun-fixture"), pgroup: true, out: $stderr)
Process.waitpid(pid)
puts "exit=#{$?.exitstatus}"
```

The child reported that `cd` failed, then printed `unexpected`. The parent printed `exit=0`.

After the fix, a preparation command that would create a marker file left the file absent in both CLI runs. The main CLI returned 1 and Legacy returned 2. [Audit and validation](../issues/20261201194125_shard-execution-audit.md)

## Suggested fix

Both CLIs pass the directory and command as arguments to a POSIX shell on JRuby. The shell checks `cd` before calling `exec`. Rerun the direct probe on hosted Linux and when updating the pinned JRuby version. If it reproduces, report the interpreter, JDK, and operating system upstream.

## Source

- [Alternative Ruby workflow](../../.github/workflows/alternative-rubies.yml)
- [Installed Polyrun smoke](../../usr/scripts/smoke_polyrun_engine.rb)
- [Legacy CLI specs](../../legacy/spec/workflows_spec.rb)
