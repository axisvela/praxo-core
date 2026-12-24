require_relative 'strict_json'

module Praxo
  module Contract04
    MAX_PORTABLE_INT = 2_147_483_647 unless const_defined?(:MAX_PORTABLE_INT)

    class DelegationError < StandardError
      class << self
        attr_writer :reason_code

        def reason_code
          @reason_code || (superclass.respond_to?(:reason_code) ? superclass.reason_code : 'delegation-denied')
        end
      end

      def reason
        self.class.reason_code
      end
    end

    class DelegationInputError < DelegationError
      @reason_code = 'input-denied'
    end

    class DelegationScopeError < DelegationError
      @reason_code = 'scope-denied'
    end

    class DelegationBudgetError < DelegationError
      @reason_code = 'budget-denied'
    end

    class DelegationDepthError < DelegationError
      @reason_code = 'depth-denied'
    end

    class DelegationPolicyDeniedError < DelegationError
      @reason_code = 'policy-denied'
    end

    class DelegationPolicyError < DelegationError
      @reason_code = 'policy-error'
    end

    class DelegationResetError < DelegationError
      @reason_code = 'reset-denied'
    end

    class DelegationParentError < DelegationError
      @reason_code = 'parent-denied'
    end

    class DelegationReservationError < DelegationError
      @reason_code = 'reservation-denied'
    end

    class DelegationCancelledError < DelegationError
      @reason_code = 'cancelled'
    end

    class DelegationQueueFullError < DelegationError
      @reason_code = 'queue-full'
    end

    class DelegationTimeoutError < DelegationError
      @reason_code = 'timeout'
    end

    class CandidateLimits
      MAX_INTEGER = 2_147_483_647
      UNITS = %w[childRuns modelCalls toolCalls].freeze

      attr_reader :child_runs, :model_calls, :tool_calls, :max_depth

      def initialize(child_runs, model_calls, tool_calls, max_depth)
        values = [child_runs, model_calls, tool_calls, max_depth]
        unless values.all? { |v| v.is_a?(Integer) && v.between?(0, MAX_INTEGER) }
          raise DelegationInputError, 'limits require explicit portable integers'
        end
        @child_runs = child_runs
        @model_calls = model_calls
        @tool_calls = tool_calls
        @max_depth = max_depth
        freeze
      end

      def limit_for(unit)
        case unit
        when 'childRuns' then @child_runs
        when 'modelCalls' then @model_calls
        when 'toolCalls' then @tool_calls
        else raise DelegationInputError, "unknown budget unit #{unit.inspect}"
        end
      end

      def to_a
        [child_runs, model_calls, tool_calls, max_depth]
      end

      def ==(other)
        other.is_a?(CandidateLimits) && to_a == other.to_a
      end

      def eql?(other)
        self == other
      end

      def hash
        to_a.hash
      end
    end

    module DelegationInput
      RESET_FIELDS = %w[depth maxDepth limits ledger allowNoPolicy parent policy registry].freeze
      LIMIT_KEYS = %w[childRuns modelCalls toolCalls maxDepth].freeze
      ROOT_LIMIT_KEYS = %w[childRuns modelCalls toolCalls].freeze

      module_function

      def strict_object(data)
        value = if data.is_a?(String)
                  begin
                    StrictJson.parse_bytes(data)
                  rescue StrictJson::ParseError => error
                    raise DelegationInputError, error.message
                  end
                elsif data.is_a?(Hash)
                  data
                else
                  raise DelegationInputError, 'expected JSON object'
                end
        raise DelegationInputError, 'expected JSON object' unless value.is_a?(Hash)
        raise DelegationInputError, 'expected JSON object without null values' if value.values.any?(&:nil?)

        value
      end

      def parse_limits(data)
        fields = strict_object(data)
        fields = fields.transform_keys(&:to_s) unless data.is_a?(String)
        raise DelegationInputError, 'limits require exactly four fields' unless fields.keys.sort == LIMIT_KEYS.sort

        CandidateLimits.new(fields['childRuns'], fields['modelCalls'], fields['toolCalls'], fields['maxDepth'])
      end

      def limits_from_root(root)
        fields = strict_object(root)
        fields = fields.transform_keys(&:to_s)
        limits = strict_object(fields['limits'])
        limits = limits.transform_keys(&:to_s) unless fields['limits'].is_a?(String)
        raise DelegationInputError, 'limits require exactly three fields' unless limits.keys.sort == ROOT_LIMIT_KEYS.sort

        max_depth = fields['maxDepth']
        CandidateLimits.new(limits['childRuns'], limits['modelCalls'], limits['toolCalls'], max_depth)
      end

      def parse_launch(data)
        fields = strict_object(data)
        if (RESET_FIELDS & fields.keys).any?
          raise DelegationResetError, 'attempted delegation control reset'
        end
        unless fields.keys.sort == %w[prompt tools].sort
          raise DelegationInputError, 'launch requires prompt and tools'
        end

        prompt = fields['prompt']
        scope = fields['tools']
        unless prompt.is_a?(String) && scope.is_a?(Array) && scope.all? { |item| item.is_a?(String) }
          raise DelegationInputError, 'launch prompt must be string and tools string array'
        end
        [prompt.dup, scope.map(&:dup)]
      end
    end
  end
end
