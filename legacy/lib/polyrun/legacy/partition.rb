module Polyrun
  module Legacy
    module Partition
      module_function

      def round_robin(paths, workers)
        distribute(paths.sort, workers)
      end

      def distribute(paths, workers)
        unless workers.is_a?(Integer) && workers > 0
          raise ArgumentError, "workers must be a positive integer"
        end

        count = paths.empty? ? workers : [workers, paths.length].min
        shards = Array.new(count) { [] }
        paths.each_with_index { |path, index| shards[index % workers] << path }
        shards
      end
    end
  end
end
