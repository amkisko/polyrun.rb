# frozen_string_literal: true

# Two workers, one lease each, two attempts per path. Lease identity is
# abstracted by owner because only the current lease is enabled in the model.
QueueState = Data.define(:pending, :leases, :attempts, :done, :failed) do
  def self.explore(paths)
    start = new(paths, {}, {}, [], [])
    witnesses = {start => []}
    frontier = [start]
    edges = 0
    until frontier.empty?
      state = frontier.shift
      state.transitions do |action, target|
        trace = witnesses.fetch(state) + [action]
        yield trace, target
        edges += 1
        next if witnesses.key?(target)

        witnesses[target] = trace
        frontier << target
      end
    end
    [witnesses.size, edges, witnesses.values.map(&:size).max]
  end

  def transitions
    %w[one two].each do |owner|
      held = leases[owner]
      if held
        held.uniq.each do |path|
          yield [:ack, owner, path], acknowledge(owner, path)
        end
        yield [:finish, owner], finish(owner) if held.size > 1
        yield [:reclaim, owner], reclaim(owner)
      else
        1.upto([pending.length, 2].min) do |size|
          batch = pending.take(size)
          yield [:claim, owner, batch], with(pending: pending.drop(size), leases: leases.merge(owner => batch))
        end
      end
    end
  end

  def acknowledge(owner, path)
    rest = leases.fetch(owner).dup
    rest.delete_at(rest.index(path))
    active = rest.empty? ? leases.except(owner) : leases.merge(owner => rest)
    with(leases: active, attempts: attempts.except(path), done: done + [path])
  end

  def finish(owner)
    leases.fetch(owner).reduce(self) { |state, path| state.acknowledge(owner, path) }
  end

  def reclaim(owner)
    counts = attempts.dup
    returned, quarantined = leases.fetch(owner).partition do |path|
      counts[path] = counts.fetch(path, 0) + 1
      counts[path] < 2
    end
    with(leases: leases.except(owner), attempts: counts, pending: returned + pending, failed: failed + quarantined)
  end
end
