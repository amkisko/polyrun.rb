# frozen_string_literal: true

require "mkmf"

create_makefile("polyrun_coverage_merge")
unless enable_config("required-native", false)
  # RubyGems runs clean, all, and install separately. Only the build may fall back.
  File.rename("Makefile", "Makefile.native")
  ruby = %("#{RbConfig.ruby.gsub("$") { "$$" }}")
  skipped = ".native-build-skipped"
  reset = "#{ruby} -e \"File.delete('#{skipped}') if File.exist?('#{skipped}')\""
  native_make = "$(MAKE) -f Makefile.native"
  File.write("Makefile", <<~MAKE)
    all:
    \t@#{reset}
    \t@#{native_make} all || #{ruby} -e "File.write('#{skipped}', ''); warn 'Polyrun will use Ruby to merge coverage.'"

    install:
    \t@#{ruby} -e "exec(*ARGV, close_others: false) unless File.exist?('#{skipped}')" -- #{native_make} install

    clean:
    \t@#{native_make} clean
    \t@#{reset}

    .PHONY: all install clean
  MAKE
end
