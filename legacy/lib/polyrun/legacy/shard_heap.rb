module Polyrun
  module Legacy
    module Partition
      class ShardHeap
        def initialize(count)
          @loads = Array.new(count) { |index| [0.0, index] }
        end

        def assign(weight)
          lightest = @loads.first
          lightest[0] += weight
          sift_down
          lightest[1]
        end

        private

        def sift_down
          index = 0
          loop do
            left = 2 * index + 1
            break if left >= @loads.length

            right = left + 1
            child = (right < @loads.length && (@loads[right] <=> @loads[left]) < 0) ? right : left
            break if (@loads[index] <=> @loads[child]) <= 0

            @loads[index], @loads[child] = @loads[child], @loads[index]
            index = child
          end
        end
      end
    end
  end
end
