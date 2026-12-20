# frozen_string_literal: true

module Polyrun
  module Queue
    class FileStore
      # Keep the per-lease lock, never the queue lock, across external work.
      def with_active_lease(lease_id:, worker_id:)
        guard = nil
        with_lock do
          leases = read_leases
          lease = owned_lease(leases, lease_id, worker_id)
          guard = File.open(File.join(@root, execution_name(lease_id)), File::RDONLY | File::CREAT | File::NOFOLLOW, 0o600)
          raise Polyrun::Error, "lease already executing" unless guard.flock(File::LOCK_EX | File::LOCK_NB)

          lease["heartbeat_at"] = Time.now.utc.iso8601(9)
          write_leases!(leases)
        end
        # A surviving command may still hold this lock after an interrupted wait.
        result = yield guard
        File.unlink(guard.path)
        result
      ensure
        guard&.close
      end

      private

      def execution_name(lease_id)
        raise Polyrun::Error, "invalid lease identity" unless /\A[a-zA-Z0-9_-]+\z/.match?(lease_id)

        "executing-#{lease_id}.lock"
      end

      def executing?(lease_id, names)
        name = execution_name(lease_id)
        return false unless names.key?(name)

        File.open(File.join(@root, name), File::RDWR | File::NOFOLLOW) do |guard|
          return true unless guard.flock(File::LOCK_EX | File::LOCK_NB)

          # A worker may have died without unlinking its lock file.
          File.unlink(guard.path)
          false
        end
      rescue Errno::ENOENT
        false
      end
    end
  end
end
