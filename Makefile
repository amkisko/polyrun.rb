.PHONY: trunk-fmt trunk-check lint native-extension native-extension-test release release-legacy test test-coverage smoke-legacy smoke-engine smoke-spinel bench bench-load bench-calibrate bench-cooker-propose bench-cooker-gate properties graph mutate observe measure quality-self clean

# macOS Xcode linkers can reject arm64e.x1 stubs in newer MacOSX SDKs; prefer CLT when present.
# Override with DEVELOPER_DIR=... or NATIVE_EXTENSION_MAKE=... when a different toolchain is required.
ifeq ($(shell uname -s),Darwin)
  ifneq ($(wildcard /Library/Developer/CommandLineTools/usr/bin/make),)
    export DEVELOPER_DIR ?= /Library/Developer/CommandLineTools
    NATIVE_EXTENSION_MAKE ?= /Library/Developer/CommandLineTools/usr/bin/make
  endif
endif
NATIVE_EXTENSION_MAKE ?= $(MAKE)

trunk-fmt:
	trunk fmt

trunk-check:
	trunk check

lint:
	bundle exec rubocop
	bundle exec rbs -I sig validate

native-extension:
	cd ext/polyrun_coverage_merge && ruby extconf.rb --enable-required-native && $(NATIVE_EXTENSION_MAKE) clean && $(NATIVE_EXTENSION_MAKE)
	bundle exec ruby -r polyrun/coverage/merge -e 'abort("native extension failed to load") unless Polyrun::Coverage::Merge.native_acceleration?'

NATIVE_EXTENSION_SPECS := \
	spec/polyrun/coverage/merge_native_spec.rb \
	spec/polyrun/coverage/merge_native_html_spec.rb \
	spec/polyrun/coverage/native_integer_contract_spec.rb \
	spec/polyrun/coverage/branch_contract_spec.rb

native-extension-test:
	bundle exec rspec $(NATIVE_EXTENSION_SPECS)

release:
	ruby usr/bin/release.rb

release-legacy:
	ruby usr/bin/release_legacy.rb

test: lint
	rm -rf coverage
	POLYRUN_WORKER_OUTPUT_ROUTING=1 POLYRUN_WORKER_OUTPUT_PREFIX=0 \
		bundle exec polyrun parallel-rspec --workers 5 --merge-failures

smoke-legacy:
	ruby usr/scripts/smoke_polyrun_legacy.rb

smoke-engine:
	ruby usr/bin/release.rb --build-only
	ruby usr/scripts/smoke_polyrun_engine.rb tmp/release

smoke-spinel:
	ruby usr/scripts/smoke_polyrun_spinel.rb

properties:
	bundle exec polyrun --suite properties validate
	bundle exec polyrun --suite properties property run --seed 42

graph:
	mkdir -p tmp
	bundle exec polyrun graph index

mutate:
	@mkdir -p tmp
	@bundle exec polyrun --suite self mutate --output tmp/self-mutation.json > tmp/self-mutation.stdout; \
	status=$$?; \
	if [ $$status -ne 0 ]; then cat tmp/self-mutation.stdout; exit $$status; fi; \
	ruby -rjson -e 'report = JSON.parse(File.read(ARGV.fetch(0))); abort "self mutate: incomplete report" unless report["ok"]; puts "self mutate: #{report.fetch("killed")} killed, #{report.fetch("survived")} survived"' tmp/self-mutation.json
	@bundle exec polyrun --suite properties mutate --output tmp/properties-mutation.json > tmp/properties-mutation.stdout; \
	status=$$?; \
	if [ $$status -ne 0 ]; then cat tmp/properties-mutation.stdout; exit $$status; fi; \
	ruby -rjson -e 'report = JSON.parse(File.read(ARGV.fetch(0))); abort "properties mutate: incomplete report" unless report["ok"]; puts "properties mutate: #{report.fetch("killed")} killed, #{report.fetch("survived")} survived"' tmp/properties-mutation.json


observe:
	mkdir -p tmp
	bundle exec polyrun --suite self observe

measure:
	mkdir -p tmp
	bundle exec polyrun --suite self measure

quality-self: properties graph mutate observe measure

bench: bench-load

bench-load:
	bundle exec ruby benchmarks/load.rb

bench-calibrate:
	bundle exec ruby benchmarks/cooker.rb

bench-cooker-propose:
	SCENARIO=propose bundle exec ruby benchmarks/cooker.rb

bench-cooker-gate:
	SCENARIO=gate MERGE_FILES=60 MERGE_LINES=80 MERGE_FRAGMENTS=10 bundle exec ruby benchmarks/cooker.rb

clean:
	-rm -f *.gem
	-rm -rf coverage tmp .bundle vendor/bundle .pray/cache
	-find examples -depth -type d \
		\( -name log -o -name tmp -o -name storage -o -name node_modules -o -name coverage \) \
		-exec rm -rf {} +
	-find examples -depth -type d -path '*/vendor/bundle' -exec rm -rf {} +
	-find examples -depth -type d \
		\( -path '*/lib/demo/lattice' -o -path '*/spec/demo/lattice' \) \
		-exec rm -rf {} +
	-find examples -type f -path '*/spec/paths.txt' -delete
	-rm -rf examples/*/*/public/vite*
