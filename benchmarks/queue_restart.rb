# frozen_string_literal: true

require "polyrun/error"
require "polyrun/queue/file_store"

# Run inside a disposable guest. The host stops the guest at the serial marker.
module QueueRestart
  POINTS = %w[chunks lease intent completion quarantine reply retry reset fold handoff].freeze
  PATHS = Array.new(501) { |index| "item-#{index}" }.freeze

  module_function

  def stop
    puts "CUT_HERE"
    $stdout.flush
    sleep
  end

  def intercept(root, point)
    target = case point
    when "chunks", "retry" then File.join(root, "pending")
    when "completion", "reset" then File.join(root, "done.jsonl")
    when "quarantine" then File.join(root, "failed.jsonl")
    else root
    end
    File.prepend(Module.new do
      define_method(:fsync) do
        result = super()
        if path == target && File.exist?(File.join(root, "intent.json"))
          published = File.exist?(File.join(root, "leases.json"))
          if point == "handoff"
            leases = JSON.parse(File.read(File.join(root, "leases.json")))
            QueueRestart.stop if leases == JSON.parse(File.read(File.join(root, "intent.json"))).fetch("leases")
          elsif point == "fold"
            QueueRestart.stop unless JSON.parse(File.read(File.join(root, "path_attempts.json"))).key?(PATHS.first)
          elsif point != "lease" || published
            QueueRestart.stop
          end
        end
        result
      end
    end)
  end

  def cut_reset(store, point, lease)
    store.reclaim_lease!(lease)
    replacement = store.claim!(worker_id: "two", batch_size: 501).fetch("lease_id")
    store.ack_paths!(lease_id: replacement, worker_id: "two", paths: PATHS.take(1))
    intercept(store.root, point)
    store.ack_paths!(lease_id: replacement, worker_id: "two", paths: [PATHS[1]])
    store.reclaim_lease!(replacement)
    raise "checkpoint not reached"
  end

  def cut_handoff(store, lease)
    store.reclaim_lease!(lease)
    other = Polyrun::Queue::FileStore.new(store.root)
    first = store.claim!(worker_id: "first", batch_size: 250).fetch("lease_id")
    second = other.claim!(worker_id: "second", batch_size: 251).fetch("lease_id")
    store.ack_paths!(lease_id: first, worker_id: "first", paths: [PATHS.first])
    intercept(store.root, "handoff")
    other.ack_paths!(lease_id: second, worker_id: "second", paths: [PATHS[250]])
    raise "handoff not reached"
  end

  def cut(store, point)
    store.init!(PATHS)
    intercept(store.root, point) if %w[chunks lease].include?(point)
    lease = store.claim!(worker_id: "one", batch_size: 501).fetch("lease_id")
    return cut_handoff(store, lease) if point == "handoff"
    return cut_reset(store, point, lease) if %w[reset fold].include?(point)
    if point == "retry"
      intercept(store.root, point)
      store.reclaim_lease!(lease)
      raise "checkpoint not reached"
    end
    intercept(store.root, point) if %w[intent completion].include?(point)
    store.ack_paths!(lease_id: lease, worker_id: "one", paths: PATHS.take(2))
    stop if point == "reply"

    intercept(store.root, point) if point == "quarantine"
    store.reclaim_lease!(lease)
    raise "checkpoint not reached"
  end

  def rows(root, file)
    path = File.join(root, file)
    File.exist?(path) ? File.readlines(path).map { |line| JSON.parse(line) } : []
  end

  def verify(store, pending, completed, failed, held)
    2.times do
      state = store.status(detailed: true)
      raise "wrong counts" unless state.values_at("pending", "done", "leases") ==
        [pending.size, completed.size, held.empty? ? 0 : 1]
      raise "wrong completions" unless rows(store.root, "done.jsonl") == completed
      raise "wrong quarantine" unless rows(store.root, "failed.jsonl").map { |row| row.fetch("path") } == failed
    end
  end

  def check_attempts(store, point, failed)
    counted = (point == "retry") ? PATHS : failed
    expected = counted.to_h { |path| [path, 1] }
    file = File.join(store.root, "path_attempts.json")
    actual = File.exist?(file) ? JSON.parse(File.read(file)) : {}
    raise "wrong retry history" unless actual == expected
  end

  def exhaust_retry(store, lease)
    raise "missing reclaims" unless store.reclaim_lease!(lease) == PATHS.size

    verify(store, [], [], PATHS, [])
    failures = rows(store.root, "failed.jsonl")
    raise "wrong retry count" unless failures.all? { |row| row.values_at("worker_id", "attempts") == ["two", 2] }
  end

  def check_reset(store, point)
    completed = PATHS.take(2)
    rest = PATHS.drop(2)
    if point == "reset"
      verify(store, [], completed, [], rest)
      raise "wrong reclaim" unless store.reclaim!(worker_id: "two") == rest.size
    end
    verify(store, [], completed, rest, [])
    attempts = JSON.parse(File.read(File.join(store.root, "path_attempts.json")))
    raise "wrong counters after reset" unless attempts == rest.to_h { |path| [path, 2] }

    puts "CHECK_OK"
  end

  def check_lease(store, completed, held)
    lease = store.status(detailed: true).fetch("lease_details").first.fetch("lease_id")
    store.ack!(worker_id: "one", lease_id: lease)
    raise "wrong lease" unless rows(store.root, "done.jsonl") == completed + held
  end

  def check_handoff(store)
    2.times do
      raise "wrong handoff" unless store.status == {"pending" => 0, "leases" => 2, "done" => 2}
    end
    raise "lost lease" unless store.reclaim!(older_than: 0) == 499

    failed = PATHS.drop(251) + PATHS[1...250]
    verify(store, [], [PATHS.first, PATHS[250]], failed, [])
    attempts = JSON.parse(File.read(File.join(store.root, "path_attempts.json")))
    raise "wrong handoff counts" unless attempts == failed.to_h { |path| [path, 2] }

    puts "CHECK_OK"
  end

  def check(store, point)
    return check_handoff(store) if point == "handoff"
    return check_reset(store, point) if %w[reset fold].include?(point)

    pending = %w[chunks retry].include?(point) ? PATHS : []
    completed = %w[chunks lease retry].include?(point) ? [] : PATHS.take(2)
    failed = (point == "quarantine") ? PATHS.drop(2) : []
    held = PATHS - pending - completed - failed
    verify(store, pending, completed, failed, held)
    check_attempts(store, point, failed)
    check_lease(store, completed, held) if held.any?
    claim = store.claim!(worker_id: "two", batch_size: 501)
    raise "wrong remainder" unless claim.fetch("paths") == pending

    exhaust_retry(store, claim.fetch("lease_id")) if point == "retry"
    puts "CHECK_OK"
  end
end

if $PROGRAM_NAME == __FILE__
  mode, root, point = ARGV
  abort "expected cut|check DIRECTORY POINT" unless %w[cut check].include?(mode) && QueueRestart::POINTS.include?(point)
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = %w[retry reset fold handoff].include?(point) ? "2" : "1"
  store = Polyrun::Queue::FileStore.new(root)
  (mode == "cut") ? QueueRestart.cut(store, point) : QueueRestart.check(store, point)
end
