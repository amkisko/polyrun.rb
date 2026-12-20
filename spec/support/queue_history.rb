# frozen_string_literal: true

# Complete single-path calls by one worker label, at most one reclaim per path.
# Lease ids bind observed claims to later calls even when the owner is shared.
class QueueHistory
  Call = Data.define(:operation, :lease, :start, :finish, :reply)

  def initialize(pending:, active:, done: 0, seen: active.keys)
    @pending = pending
    @active = active
    @done = done
    @seen = seen
  end

  def explains?(calls)
    return true if calls.empty?

    # A call starting after any outstanding reply cannot be next.
    earliest_reply = calls.map(&:finish).min
    calls.each_with_index.any? do |call, index|
      next false if call.start > earliest_reply

      state = advance(call)
      next false unless state

      remaining = calls.dup
      remaining.delete_at(index)
      state.explains?(remaining)
    end
  end

  private

  def advance(call)
    lease = call.lease
    held = @active.key?(lease)
    case call.operation
    when :status
      self if call.reply == [@pending.length, @done, @active.keys.sort]
    when :claim
      claim(call.reply)
    when :ack, :heartbeat
      return self if !held && call.reply == :stale
      return unless held && call.reply == true
      return self if call.operation == :heartbeat

      self.class.new(pending: @pending, active: @active.except(lease), done: @done + 1, seen: @seen)
    when :reclaim
      return self if !held && call.reply == 0
      return unless held && call.reply == 1

      self.class.new(pending: [@active.fetch(lease)] + @pending, active: @active.except(lease), done: @done, seen: @seen)
    end
  end

  def claim(reply)
    return self if @pending.empty? && reply == [nil, []]

    lease, paths = reply
    return if @pending.empty? || !lease || @seen.include?(lease) || paths != @pending.take(1)

    self.class.new(pending: @pending.drop(1), active: @active.merge(lease => @pending.first),
      done: @done, seen: @seen + [lease])
  end
end
