#!/usr/bin/env ruby

fields = %w[POLYRUN_SHARD_INDEX POLYRUN_SHARD_TOTAL TEST_ENV_NUMBER POLYRUN_HOOKS_DISABLE]
puts((fields.map { |field| ENV[field] } + ARGV).join("\t"))
