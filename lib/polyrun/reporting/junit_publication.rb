# frozen_string_literal: true

module Polyrun
  module Reporting
    module Junit
      module_function

      def write_from_json_file(json_path, output_path:, format: "xml")
        write_document(read_document(json_path), output_path, format, [json_path])
      end

      def merge_rspec_json_files(paths, output_path:, format: "xml")
        raise Polyrun::Error, "report-junit: no input files" if paths.empty?

        cases = []
        paths.each_with_index do |path, index|
          cases.concat(read_document(path, index: index + 1).fetch("testcases"))
        end
        doc = from_polyrun_hash("name" => "merged #{paths.size} RSpec JSON file(s)", "testcases" => cases)
        write_document(doc, output_path, format, paths)
      end

      def write_from_hash(data, output_path:, format: "xml")
        write_document(parse_input(data), output_path, format)
      end

      def destination(output_path, sources)
        path = File.symlink?(output_path) ? File.realpath(output_path) : output_path
        if File.exist?(path)
          raise Polyrun::Error, "report-junit: expected a regular output file" unless File.file?(path)
          raise Polyrun::Error, "report-junit: output overlaps input" if sources.any? { |source| File.identical?(path, source) }
        end

        path
      end

      def write_document(doc, output_path, format, sources = [])
        require "tempfile"
        path = destination(output_path, sources)
        body = render(doc, format: format)
        Tempfile.create(".polyrun-junit", File.dirname(path)) do |file|
          file.binmode
          file.write(body)
          file.flush
          file.chmod(File.exist?(path) ? File.stat(path).mode & 0o777 : 0o666 & ~File.umask)
          file.fsync
          file.close
          File.rename(file.path, path)
        end
        replaced = true
        File.open(File.dirname(path), &:fsync)
        output_path
      rescue SystemCallError => error
        raise Polyrun::Error, "report-junit: replaced #{output_path} but directory sync failed: #{error.message}" if replaced

        raise Polyrun::Error, "report-junit: cannot write #{output_path}: #{error.message}"
      end
      private_class_method :destination, :write_document
    end
  end
end
