# frozen_string_literal: true

require "json"
require "digest"
require "tempfile"

module Polyrun
  module Quality
    module Evidence
      LIMIT = 16_777_216

      class UniqueKeys < Hash
        def []=(key, value)
          raise ArgumentError if key?(key)

          super
        end
      end

      module_function

      def canonical(value, depth = 0)
        raise ArgumentError if depth > 64

        case value
        when Array then value.map { |item| canonical(item, depth + 1) }
        when Hash
          value.keys.sort_by { |key| string(key).encode(Encoding::UTF_16BE) }.to_h do |key|
            [key, canonical(value.fetch(key), depth + 1)]
          end
        when Integer
          raise ArgumentError if value.abs >= 2**53

          value
        when String then string(value)
        when TrueClass, FalseClass, NilClass then value
        else raise ArgumentError
        end
      end

      def string(value)
        raise ArgumentError unless value.is_a?(String) && value.valid_encoding? &&
          [Encoding::UTF_8, Encoding::US_ASCII].include?(value.encoding)

        value
      end

      def encode(value)
        JSON.generate(canonical(value))
      end

      def digest(value)
        Digest::SHA256.hexdigest(encode(value))
      end

      def parse(raw)
        raise ArgumentError if raw.bytesize > LIMIT

        canonical(JSON.parse(string(raw.dup.force_encoding("UTF-8")), max_nesting: 64, object_class: UniqueKeys,
          allow_duplicate_key: false, allow_comments: false, allow_invalid_escape: false))
      rescue JSON::ParserError, EncodingError
        raise ArgumentError
      end

      def path(relative, root: Dir.pwd)
        raise ArgumentError unless relative.is_a?(String) && !relative.empty? && !relative.start_with?("~") && !relative.include?("\\") &&
          relative.split("/", -1).none? { |part| ["", ".", ".."].include?(part) }

        name = File.expand_path(relative, root)
        raise ArgumentError unless File.realpath(name) == name

        name
      end

      def private!(stat)
        raise ArgumentError unless stat.owned? && (stat.mode & 0o077).zero?
      end

      def read(relative, private_file: false, root: Dir.pwd)
        name = path(relative, root: root)
        raise ArgumentError unless File.file?(name)

        File.open(name, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
          raise ArgumentError unless file.stat.file?
          private!(file.stat) if private_file
          bytes = file.binmode.read(LIMIT + 1) || "".b
          raise ArgumentError if bytes.bytesize > LIMIT

          bytes
        end
      end

      def publish(destination, payload)
        raise ArgumentError if payload.bytesize > LIMIT

        parent = File.dirname(destination)
        raise IOError unless File.realpath(parent) == parent

        Tempfile.create([".polyrun-", ".tmp"], parent) do |file|
          file.binmode.write(payload)
          file.flush
          file.fsync
          File.link(file.path, destination)
        end
      end
    end
  end
end
