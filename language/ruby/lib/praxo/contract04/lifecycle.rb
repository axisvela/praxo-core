require 'timeout'
require_relative 'config_schema'

module Praxo
  module Contract04
    class PartialResourceError < StandardError
      attr_reader :resource

      def initialize(resource)
        super('candidate resource preparation failed')
        @resource = resource
      end
    end

    class Lease
      attr_reader :resource, :open_error

      def initialize(operation, close_operation = nil)
        @close_operation = close_operation
        @mutex = Mutex.new
        @cv = ConditionVariable.new
        @release_requested = false
        @open_done = false
        @close_started = false
        @close_done = false
        @resource = nil
        @open_error = nil
        @close_error = nil
        @open_thread = Thread.new { run_open(operation) }
      end

      def wait_open(timeout)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
        @mutex.synchronize do
          until @open_done
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            return false if remaining <= 0

            @cv.wait(@mutex, remaining)
          end
        end
        @open_error.nil? && !@resource.nil?
      end

      def release
        @mutex.synchronize do
          @release_requested = true
        end
        maybe_start_close
        @mutex.synchronize do
          @cv.wait(@mutex) until @close_done
        end
        raise @close_error if @close_error

        nil
      end

      private

      def run_open(operation)
        resource = nil
        error = nil
        begin
          resource = operation.call
        rescue PartialResourceError => partial
          resource = partial.resource
          error = partial
        rescue StandardError => caught
          error = caught
        end
        @mutex.synchronize do
          @resource = resource
          @open_error = error
          @open_done = true
          @cv.broadcast
        end
        maybe_start_close
      end

      def maybe_start_close
        @mutex.synchronize do
          return unless @release_requested && @open_done && !@close_started

          @close_started = true
          Thread.new { perform_close }
        end
      end

      def perform_close
        error = nil
        begin
          target = @resource
          if target
            if @close_operation
              @close_operation.call(target)
            elsif target.respond_to?(:close)
              target.close
            else
              raise ArgumentError, 'candidate transport has no close operation'
            end
          end
        rescue StandardError => caught
          error = caught
        end
        @mutex.synchronize do
          @close_error = error
          @close_done = true
          @cv.broadcast
        end
      end
    end

    class ResourceLifetime
      CLEANUP_MESSAGE = 'candidate resource cleanup did not complete successfully'.freeze

      def initialize(cleanup_timeout: 1.0)
        @cleanup_timeout = cleanup_timeout
        @mutex = Mutex.new
        @entries = []
        @cleanup_thread = nil
        @cleanup_diagnostics = nil
      end

      def own(path, operation = nil, &block)
        closer = operation || block
        @mutex.synchronize do
          raise RuntimeError, 'candidate cleanup has already started' if @cleanup_thread

          @entries << [Array(path).dup.freeze, closer]
        end
      end

      def release(timeout = nil)
        entries = @mutex.synchronize { @entries.dup }
        return [] if entries.empty?

        thread = @mutex.synchronize { @cleanup_thread ||= Thread.new { run_cleanup(entries) } }
        finished = timeout ? thread.join(timeout) : thread.join
        unless finished
          return [Diagnostic.new('binding', 'CONFIG_CLEANUP_INCOMPLETE', [], CLEANUP_MESSAGE)]
        end

        @mutex.synchronize { duplicate_diagnostics(@cleanup_diagnostics || []) }
      end

      private

      def run_cleanup(entries)
        diagnostics = []
        entries.reverse_each do |path, closer|
          box = []
          worker = Thread.new do
            begin
              closer.call
            rescue StandardError => caught
              box << caught
            end
          end
          joined = worker.join(@cleanup_timeout)
          if joined.nil?
            diagnostics << Diagnostic.new('binding', 'CONFIG_CLEANUP_INCOMPLETE', path.dup, CLEANUP_MESSAGE)
          elsif box.any?
            code = box.first.is_a?(Timeout::Error) ? 'CONFIG_CLEANUP_INCOMPLETE' : 'CONFIG_CLEANUP_FAILED'
            diagnostics << Diagnostic.new('binding', code, path.dup, CLEANUP_MESSAGE)
          end
        end
        @mutex.synchronize { @cleanup_diagnostics = diagnostics }
      end

      def duplicate_diagnostics(diagnostics)
        diagnostics.map { |item| Diagnostic.new(item.stage, item.code, item.path.dup, item.message) }
      end
    end
  end
end
