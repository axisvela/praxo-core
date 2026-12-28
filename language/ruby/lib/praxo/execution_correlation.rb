module Praxo
  class ExecutionCorrelation
    CORRELATION_KEY = :praxo_execution_correlation

    attr_reader :run_id, :root_run_id, :parent_run_id, :session_id

    def initialize(run_id:, root_run_id:, parent_run_id:, session_id:)
      @run_id = run_id.to_s.freeze
      @root_run_id = root_run_id.to_s.freeze
      @parent_run_id = parent_run_id.to_s.freeze
      @session_id = session_id.to_s.freeze
      freeze
    end

    def self.current
      Thread.current[CORRELATION_KEY]
    end
  end
end
