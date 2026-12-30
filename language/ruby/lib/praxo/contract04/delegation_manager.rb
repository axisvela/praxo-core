require_relative '../delegation'
require_relative 'delegation_node'

module Praxo
  module Contract04
    module SubagentStatus
      QUEUED = 'queued'.freeze
      RUNNING = 'running'.freeze
      COMPLETED = 'completed'.freeze
      FAILED = 'failed'.freeze
      CANCELED = 'canceled'.freeze
    end

    class DelegationHandle
      attr_reader :id, :node, :manager

      def initialize(manager, node, id)
        @manager = manager
        @node = node
        @id = id
        freeze
      end
    end

    class DelegationManager
      QueuedTask = Struct.new(:handle, :prompt, :task, :done, :runner_entered, keyword_init: true)

      attr_reader :workers_count, :capacity

      def initialize(root, *args, workers: nil, capacity: nil, runner: nil, before_claim: nil)
        workers = workers || args[0] || 4
        capacity = capacity || args[1] || 64
        raise DelegationInputError, 'manager root must be a root node' unless root.is_a?(DelegationNode) && root.depth == 0 && root.parent.nil?
        unless workers.is_a?(Integer) && workers.between?(1, 1024) && capacity.is_a?(Integer) && capacity.between?(1, 65536)
          raise DelegationInputError, 'invalid worker or queue capacity'
        end
        raise DelegationInputError, 'runner must provide run' if runner && !runner.respond_to?(:run)

        @root_node = root
        @workers_count = workers
        @capacity = capacity
        @runner = runner
        @before_claim = before_claim
        @mutex = Mutex.new
        @cv = ConditionVariable.new
        @queue = []
        @tasks = {}
        @handles = {}
        @sequence = 0
        @closed = false
        @root_handle = DelegationHandle.new(self, root, 'root')
        @workers = Array.new(workers) { Thread.new { work_loop } }
      end

      def root
        @root_handle
      end

      def owns?(handle)
        @mutex.synchronize { owns_locked?(handle) }
      end

      def launch_json(parent, data)
        prompt, scope = DelegationInput.parse_launch(data)
        launch(parent, prompt, scope)
      end

      def launch(parent, prompt, scope, additional_policy = nil)
        @mutex.synchronize do
          raise DelegationParentError, 'unknown or foreign parent handle' unless owns_locked?(parent)
          raise DelegationCancelledError, 'manager is closed' if @closed
          raise DelegationQueueFullError, 'delegation queue capacity reached' if @queue.length >= @capacity

          node = parent.node.child(scope, additional_policy)
          @sequence += 1
          handle = DelegationHandle.new(self, node, "child-#{@sequence}")
          now = timestamp
          task = Praxo::Delegation::SubagentTask.new(
            id: handle.id, parent_session_id: parent.id, agent_id: 'candidate',
            mode: 'isolated', status: SubagentStatus::QUEUED,
            output: '', error: '', created_at: now, updated_at: now
          )
          queued = QueuedTask.new(
            handle: handle, prompt: prompt.to_s.dup, task: task, done: false, runner_entered: false
          )
          @handles[handle.id] = handle
          @tasks[handle.id] = queued
          @queue << queued
          @cv.broadcast
          handle
        end
      end

      def cancel(handle)
        @mutex.synchronize do
          raise DelegationParentError, 'unknown parent handle' unless owns_locked?(handle)
        end
        handle.node.cancel
        @mutex.synchronize do
          @tasks.each_value do |queued|
            if queued.task.status == SubagentStatus::QUEUED && queued.handle.node.cancelled?
              finish_locked(queued, SubagentStatus::CANCELED)
            end
          end
          @queue.reject!(&:done)
        end
        nil
      end

      def wait(handle, timeout = nil)
        @mutex.synchronize do
          unless owns_locked?(handle) && !handle.equal?(@root_handle)
            raise DelegationParentError, 'unknown or non-task handle'
          end
          queued = @tasks[handle.id]
          deadline = timeout ? Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout : nil
          until queued.done
            if deadline
              remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
              raise DelegationTimeoutError, 'delegation wait timed out' if remaining <= 0

              @cv.wait(@mutex, remaining)
            else
              @cv.wait(@mutex)
            end
          end
          Praxo::Delegation::SubagentTask.new(**queued.task.to_h)
        end
      end

      def close(timeout = nil)
        @mutex.synchronize do
          unless @closed
            @closed = true
            @tasks.each_value do |queued|
              finish_locked(queued, SubagentStatus::CANCELED) if queued.task.status == SubagentStatus::QUEUED
            end
            @queue.clear
          end
          @cv.broadcast
        end
        @root_node.cancel
        deadline = timeout ? Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout : nil
        @workers.each do |worker|
          if deadline
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            return false if remaining <= 0 && worker.alive?

            worker.join(remaining) if remaining.positive?
          else
            worker.join
          end
        end
        @workers.none?(&:alive?)
      end

      private

      def owns_locked?(handle)
        return false unless handle.is_a?(DelegationHandle) && handle.manager.equal?(self)
        return true if handle.equal?(@root_handle)

        known = @handles[handle.id]
        known && known.equal?(handle)
      end

      def work_loop
        loop do
          queued = @mutex.synchronize do
            @cv.wait(@mutex) while @queue.empty? && !@closed
            break if @closed

            @queue.shift
          end
          break if queued.nil?

          if @before_claim
            begin
              @before_claim.call(queued)
            rescue StandardError
              nil
            end
          end

          proceed = @mutex.synchronize do
            if @closed || queued.task.status != SubagentStatus::QUEUED
              finish_locked(queued, SubagentStatus::CANCELED) if queued.task.status == SubagentStatus::QUEUED
              false
            elsif queued.handle.node.cancelled?
              finish_locked(queued, SubagentStatus::CANCELED)
              false
            else
              queued.task.status = SubagentStatus::RUNNING
              queued.task.updated_at = timestamp
              true
            end
          end
          next unless proceed

          run_queued(queued)
          break if @closed
        end
      end

      def run_queued(queued)
        @mutex.synchronize { queued.runner_entered = true }
        node = queued.handle.node
        result = nil
        failure = nil
        previous_cancel = Thread.current[:praxo_delegation_cancel]
        Thread.current[:praxo_delegation_cancel] = -> { node.cancelled? || closed? }
        begin
          if @runner
            request = Praxo::Delegation::SubagentRequest.new(
              parent_session_id: queued.task.parent_session_id, agent_id: 'candidate',
              prompt: queued.prompt, mode: 'isolated'
            )
            result = @runner.run(request)
          else
            session = Praxo::Models.session(id: queued.handle.id)
            result = node.run(session, queued.prompt)
          end
        rescue StandardError => caught
          failure = caught
        ensure
          Thread.current[:praxo_delegation_cancel] = previous_cancel
        end

        @mutex.synchronize do
          canceled = node.cancelled? || @closed || queued.task.status == SubagentStatus::CANCELED ||
                     failure.is_a?(DelegationCancelledError) || Praxo.error_code(failure) == 'AGENT_CANCELLED'
          if failure.nil?
            if canceled
              finish_locked(queued, SubagentStatus::CANCELED)
            else
              output = result.respond_to?(:output) ? result.output.to_s : result.to_s
              finish_locked(queued, SubagentStatus::COMPLETED, output: output)
            end
          elsif canceled
            finish_locked(queued, SubagentStatus::CANCELED)
          else
            finish_locked(queued, SubagentStatus::FAILED, error: failure.message.to_s)
          end
        end
      end

      def closed?
        @mutex.synchronize { @closed }
      end

      def finish_locked(queued, status, output: nil, error: nil)
        return if queued.done

        queued.done = true
        queued.task.status = status
        queued.task.output = output if output
        queued.task.error = error if error
        queued.task.updated_at = timestamp
        @cv.broadcast
      end

      def timestamp
        Time.now.utc.strftime('%Y-%m-%dT%H:%M:%SZ')
      end
    end
  end
end
