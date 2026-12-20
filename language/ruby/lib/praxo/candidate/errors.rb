require_relative '../execution'

module Praxo
  module Candidate
    class Error < Praxo::Error
      attr_reader :category, :operation

      def initialize(code, category, operation)
        super(code, code)
        @category = category
        @operation = operation
      end

      def projection
        { 'code' => code, 'category' => category, 'operation' => operation }
      end

      def outcome(effect_certainty: 'unknown', effect_verified: false, retry_safe: false)
        Praxo::Execution.outcome(
          state: 'failed', reason: code,
          effect_certainty: effect_certainty,
          effect_verified: effect_verified, retry_safe: retry_safe
        )
      end

      def metric_labels(extra = {})
        Praxo::Execution.metric_labels(
          code: code, category: category, operation: operation, extra: extra
        )
      end
    end

    module Boundary
      KNOWN = {
        'AGENT_MODEL_REQUIRED' => ['configuration', 'run.validate'],
        'AGENT_POLICY_REQUIRED' => ['configuration', 'run.validate'],
        'AGENT_TOOL_SCOPE_REQUIRED' => ['configuration', 'run.validate'],
        'AGENT_INVALID_OPTIONS' => ['configuration', 'run.validate'],
        'AGENT_POLICY_DENIED' => ['governance', 'policy.authorize'],
        'AGENT_TOOL_NOT_ALLOWED' => ['governance', 'tool.authorize'],
        'AGENT_TOOL_NOT_SELECTED' => ['governance', 'tool.authorize'],
        'AGENT_INTERRUPT_UNHANDLED' => ['configuration', 'approval.decide'],
        'AGENT_INTERRUPT_DECISION_INVALID' => ['governance', 'approval.decide'],
        'TOOL_NOT_FOUND' => ['tool', 'tool.resolve'],
        'TOOL_RESULT' => ['tool', 'tool.result'],
        'AGENT_MAX_STEPS' => ['resource', 'run.execute'],
        'AGENT_MAX_TOKENS' => ['resource', 'run.execute'],
        'AGENT_CONTEXT_BUDGET' => ['resource', 'context.prepare'],
        'AGENT_TOOL_CALL_LIMIT' => ['resource', 'tool.invoke'],
        'AGENT_SUBAGENT_UPDATE_UNSUPPORTED' => ['lifecycle', 'subagent.update'],
        'AGENT_RUBRIC_FAILED' => ['governance', 'evaluation.grade'],
        'CHECKPOINT_TYPE_NOT_ALLOWED' => ['governance', 'checkpoint.decode'],
        'HTTP_BODY_TOO_LARGE' => ['resource', 'http.read'],
        'PLUGIN_NOT_ACTIVE' => ['lifecycle', 'plugin.transition'],
        'PLUGIN_INVALID_TRANSITION' => ['lifecycle', 'plugin.transition'],
        'PLUGIN_DRAIN_TIMEOUT' => ['lifecycle', 'plugin.drain'],
        'PLUGIN_DRAIN_CANCELED' => ['lifecycle', 'plugin.drain'],
        'PLUGIN_INFLIGHT_UNDERFLOW' => ['internal', 'plugin.release'],
        'AGENT_ABORTED' => ['lifecycle', 'run.execute'],
        'AGENT_MIDDLEWARE' => ['internal', 'middleware.invoke'],
        'AGENT_STREAM' => ['lifecycle', nil],
        'AGENT_OFFLOAD' => ['internal', 'tool.result'],
        'PRAXO_ERROR' => ['internal', 'run.execute'],
        'CHECKPOINT_ERROR' => ['lifecycle', 'checkpoint.store'],
        'PLUGIN_INVALID_MANIFEST' => ['configuration', 'plugin.validate'],
        'MCP_ERROR' => ['transport', 'mcp.call'],
        'MCP_PROTOCOL' => ['transport', 'mcp.call'],
        'MCP_TRANSPORT' => ['transport', 'mcp.call'],
        'MCP_HANDSHAKE' => ['transport', 'mcp.call'],
        'MCP_PAGINATION' => ['transport', 'mcp.call'],
        'MCP_DUPLICATE_TOOL' => ['configuration', 'mcp.call'],
        'MCP_TOOL_ERROR' => ['tool', 'mcp.call'],
        'MCP_RPC' => ['transport', 'mcp.call'],
        'MCP_TIMEOUT' => ['transport', 'mcp.call'],
        'MCP_CLOSED' => ['lifecycle', 'mcp.call'],
        'MCP_CANCELLED' => ['lifecycle', 'mcp.call'],
        'AGENT_POLICY_FAILED' => ['governance', 'policy.authorize'],
        'AGENT_MODEL_FAILED' => ['model', nil],
        'TOOL_ARGUMENTS_INVALID' => ['tool', 'tool.validate'],
        'TOOL_INVOCATION_FAILED' => ['tool', 'tool.invoke'],
        'AGENT_DEADLINE_EXCEEDED' => ['lifecycle', nil],
        'MIDDLEWARE_FAILED' => ['internal', 'middleware.invoke'],
        'HOOK_FAILED' => ['internal', 'hook.invoke'],
        'SINK_DELIVERY_FAILED' => ['transport', 'sink.emit'],
        'STREAM_DELIVERY_FAILED' => ['transport', 'stream.deliver'],
        'EXECUTION_CLEANUP_FAILED' => ['lifecycle', 'run.cleanup'],
        'EXECUTION_INTERNAL' => ['internal', 'run.execute'],
        'AGENT_MODEL_CALL_LIMIT' => ['resource', nil],
        'AGENT_STRUCTURED_OUTPUT' => ['model', nil],
        'AGENT_CANCELLED' => ['lifecycle', nil],
        'POLICY_ERROR' => ['governance', nil],
        'AGENT_APPROVAL_DENIED' => ['governance', nil],
        'MODEL_CONFIG' => ['configuration', 'run.validate'],
        'MODEL_HTTP' => ['transport', nil],
        'MODEL_RESPONSE' => ['model', nil],
        'MODEL_STREAM' => ['model', 'model.stream'],
        'MODEL_OPERATION_UNSUPPORTED' => ['model', nil]
      }.transform_values { |value| value.map { |item| item&.freeze }.freeze }.freeze
      MULTI = {
        'AGENT_APPROVAL_DENIED' => %w[approval.decide tool.authorize],
        'POLICY_ERROR' => %w[policy.authorize run.validate],
        'AGENT_CANCELLED' => %w[run.execute model.generate model.stream tool.invoke],
        'AGENT_DEADLINE_EXCEEDED' => %w[run.execute model.generate model.stream tool.invoke],
        'AGENT_STREAM' => %w[model.stream stream.deliver],
        'AGENT_MODEL_CALL_LIMIT' => %w[model.generate model.stream],
        'AGENT_STRUCTURED_OUTPUT' => %w[model.generate model.stream middleware.invoke],
        'MODEL_HTTP' => %w[model.generate model.stream],
        'MODEL_RESPONSE' => %w[model.generate model.stream],
        'MODEL_OPERATION_UNSUPPORTED' => %w[model.generate model.stream],
        'AGENT_MODEL_FAILED' => %w[model.generate model.stream]
      }.transform_values { |value| value.map(&:freeze).freeze }.freeze
      FALLBACK = {
        'run.validate' => ['AGENT_INVALID_OPTIONS', 'configuration'],
        'policy.authorize' => ['AGENT_POLICY_FAILED', 'governance'],
        'model.generate' => ['AGENT_MODEL_FAILED', 'model'],
        'model.stream' => ['AGENT_MODEL_FAILED', 'model'],
        'tool.resolve' => ['TOOL_NOT_FOUND', 'tool'],
        'tool.invoke' => ['TOOL_INVOCATION_FAILED', 'tool'],
        'tool.result' => ['TOOL_RESULT', 'tool'],
        'middleware.invoke' => ['MIDDLEWARE_FAILED', 'internal'],
        'hook.invoke' => ['HOOK_FAILED', 'internal'],
        'sink.emit' => ['SINK_DELIVERY_FAILED', 'transport'],
        'stream.deliver' => ['STREAM_DELIVERY_FAILED', 'transport']
      }.transform_values { |value| value.map(&:freeze).freeze }.freeze

      def self.classify(error, operation)
        return error if error.is_a?(Error)
        if error.is_a?(Praxo::Error) && (known = KNOWN[error.code])
          category, owner = known
          if owner || MULTI.fetch(error.code).include?(operation)
            return Error.new(error.code, category, owner || operation)
          end
        end
        code, category = FALLBACK.fetch(operation, ['EXECUTION_INTERNAL', 'internal'])
        Error.new(code, category, FALLBACK.key?(operation) ? operation : 'run.execute')
      end

      def self.call(operation)
        yield
      rescue StandardError => error
        classified = classify(error, operation)
        raise if classified.equal?(error)
        Praxo::Execution.secondary_errors(error).each do |secondary|
          Praxo::Execution.attach_secondary(classified, secondary)
        end
        raise classified, cause: error
      end
    end

    private_constant :Boundary
  end
end
