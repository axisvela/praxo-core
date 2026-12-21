require_relative 'errors'
require_relative 'json'
require_relative 'jsonschema'
require_relative 'models'

module Praxo
  module Middleware
    class PiiRedactor
      MAX_DEPTH = 32
      MAX_NODES = 4096
      MAX_STRING_BYTES = 1 << 20

      RULES = [
        [/[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}/, '[REDACTED:email]'],
        [/\b\d{3}-\d{2}-\d{4}\b/, '[REDACTED:ssn]'],
        [/\b(?:\d{4}[ -]?){3}\d{4}\b/, '[REDACTED:credit_card]'],
        [/\b(?:\+?1[-. ]?)?\(?\d{3}\)?[-. ]?\d{3}[-. ]?\d{4}\b/, '[REDACTED:phone]']
      ].freeze

      def redact(text)
        output = text.to_s.dup
        RULES.each { |pattern, replacement| output.gsub!(pattern, replacement) }
        output
      end

      def redact_value(value)
        case value
        when String then redact(value)
        when Array then value.map { |item| redact_value(item) }
        when Hash then value.transform_values { |item| redact_value(item) }
        else value
        end
      end

      def redact_event_value(value)
        _redact_event_value(value, 0, [1])
      end

      private

      def _redact_event_value(value, depth, nodes)
        if depth > MAX_DEPTH
          Praxo.error('POLICY_ERROR', 'pii: event data exceeds redaction max depth')
        end
        if depth > 0
          nodes[0] += 1
          if nodes[0] > MAX_NODES
            Praxo.error('POLICY_ERROR', 'pii: event data exceeds redaction max nodes')
          end
        end
        case value
        when String
          if value.bytesize > MAX_STRING_BYTES
            Praxo.error('POLICY_ERROR', 'pii: event data exceeds redaction max string size')
          end
          redact(value)
        when Array
          value.map { |item| _redact_event_value(item, depth + 1, nodes) }
        when Hash
          value.each_with_object({}) do |(key, item), out|
            out[key] = _redact_event_value(item, depth + 1, nodes)
          end
        else value
        end
      end
    end

    class StructuredOutput
      def initialize(schema:, max_repairs: 0, repairer: nil)
        @schema = schema
        @max_repairs = max_repairs
        @repairer = repairer
      end

      def apply(text)
        output = text.to_s
        (0..@max_repairs).each do |attempt|
          begin
            data = Middleware.extract_json(output)
            return [output, nil] if JsonSchema.validate(@schema, data).empty?
          rescue StandardError
            nil
          end
          break if attempt == @max_repairs && @repairer.nil?
          break unless @repairer
          repaired = @repairer.call(output)
          break if repaired.nil? || repaired.strip.empty?
          output = repaired
        end
        [nil, 'AGENT_STRUCTURED_OUTPUT']
      end
    end

    class CallLimit
      def initialize(model_limit:, tool_limit:)
        @model_limit = model_limit
        @tool_limit = tool_limit
        @runs = Hash.new { |hash, key| hash[key] = { models: 0, tools: 0 } }
        @active_runs_key = :"praxo_call_limit_runs_#{object_id}"
      end

      def before_run(state)
        (Thread.current[@active_runs_key] ||= []) << state[:run_id]
        @runs[state[:run_id]] = { models: 0, tools: 0 }
      end

      def before_model(run_id = :default)
        counts = @runs[run_id]
        counts[:models] += 1
        if @model_limit.positive? && counts[:models] > @model_limit
          Praxo.error('AGENT_MODEL_CALL_LIMIT', 'model call limit')
        end
      end

      def before_tool(run_id = :default)
        counts = @runs[run_id]
        counts[:tools] += 1
        if @tool_limit.positive? && counts[:tools] > @tool_limit
          Praxo.error('AGENT_TOOL_CALL_LIMIT', 'tool call limit')
        end
      end

      def after_run(result, _error)
        stack = Thread.current[@active_runs_key]
        run_id = stack&.pop
        Thread.current[@active_runs_key] = nil if stack&.empty?
        run_id ||= result.run_id if result.respond_to?(:run_id)
        @runs.delete(run_id) if run_id
      end
    end

    class ToolSelection
      def initialize(selected)
        @selected = selected.to_h { |name| [name, true] }
      end

      def filter(tools)
        tools.select { |tool| @selected[tool.name] }
      end

      def reject(name)
        Praxo.error('AGENT_TOOL_NOT_SELECTED', 'tool not selected') unless @selected[name]
      end
    end

    module_function

    def extract_json(text)
      value = text.to_s.strip
      if value.start_with?('```')
        newline = value.index("\n")
        value = value[(newline + 1)..] if newline
        value = value.gsub(/\A`+/, '').gsub(/`+\z/, '').strip
      end
      start = [value.index('{'), value.index('[')].compact.min
      raise Praxo::Error.new('AGENT_STRUCTURED_OUTPUT', 'output does not contain JSON') if start.nil?
      Json.parse(value[start..])
    end

    def redact(text)
      PiiRedactor.new.redact(text)
    end

    def redact_value(value)
      PiiRedactor.new.redact_value(value)
    end

    def structured_apply(schema, text, max_repairs = 0, repairer = nil)
      StructuredOutput.new(schema: schema, max_repairs: max_repairs, repairer: repairer).apply(text)
    end

    def fallback_model(fallback)
      lambda do |next_handler|
        lambda do |request|
          begin
            next_handler.call(request)
          rescue StandardError
            raise unless fallback
            fallback.call(request)
          end
        end
      end
    end
  end
end
