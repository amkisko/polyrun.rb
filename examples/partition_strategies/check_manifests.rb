# frozen_string_literal: true

require "digest"
require "json"

list, count, seed, *jobs = ARGV
total = Integer(count, 10, exception: false)
unless total&.positive? && !seed.to_s.empty? && jobs.size == 2 * total
  abort "Usage: ruby check_manifests.rb PATHS TOTAL SEED ROOT_0 MANIFEST_0 [ROOT_1 MANIFEST_1 ...]"
end

begin
  items = File.readlines(list, chomp: true).map(&:strip).reject(&:empty?)
  abort "Expected a nonempty list of project-relative examples" if items.empty?
  expected = Array.new(total) { [] }
  items.each do |item|
    parts = item.split("/")
    unless item.match?(/.+:[0-9]+\z/) && (parts & ["", ".", ".."]).empty?
      abort "Use project-relative file:line entries without dot segments"
    end
    # Unconstrained HRW chooses the largest score, breaking ties by lowest index.
    owner = (0...total).max_by { |index| Digest::SHA256.hexdigest("#{seed}\n#{item}\n#{index}") }
    expected[owner] << item
  end

  jobs.each_slice(2).with_index do |(root, file), index|
    abort "Expected an absolute project root for shard #{index}" unless root.start_with?("/")
    manifest = JSON.parse(File.read(file))
    metadata = {"strategy" => "hrw", "seed" => seed, "timing_granularity" => "example",
                "shard_index" => index, "shard_total" => total}
    unless manifest.is_a?(Hash) && metadata.all? { |key, value| value.eql?(manifest[key]) }
      abort "Unexpected plan settings for shard #{index}"
    end

    paths = manifest["paths"]
    prefix = File.join(root, "")
    unless paths.is_a?(Array) && paths.all? { |path| path.is_a?(String) && path.start_with?(prefix) }
      abort "Expected local example paths for shard #{index}"
    end
    actual = paths.map { |path| path.delete_prefix(prefix) }.tally
    abort "Wrong example assignments for shard #{index}" unless actual == expected[index].tally
  end
  puts "Checked #{items.size} example entries across #{total} shards"
rescue SystemCallError, JSON::ParserError
  abort "Could not read the path list or a plan manifest"
end
