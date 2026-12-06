module Praxo
  module Execution
    STATES = %w[succeeded failed cancelled].freeze
    EFFECT_CERTAINTIES = %w[committed no-effect unknown].freeze
    METRIC_LABEL_FIELDS = %w[code category operation].freeze

    Outcome = Struct.new(
      :state, :reason, :effect_certainty, :retry_authorized, keyword_init: true
    )

    module_function

    def outcome(state:, reason: nil, effect_certainty: 'unknown',
                effect_verified: false, retry_safe: false)
      state = state.to_s
      effect_certainty = effect_certainty.to_s
      unless STATES.include?(state)
        raise ArgumentError, "invalid execution state: #{state}"
      end
      unless EFFECT_CERTAINTIES.include?(effect_certainty)
        raise ArgumentError, "invalid effect certainty: #{effect_certainty}"
      end
      retry_authorized = effect_verified == true && retry_safe == true &&
                         effect_certainty != 'unknown'
      Outcome.new(
        state: state,
        reason: reason,
        effect_certainty: effect_certainty,
        retry_authorized: retry_authorized
      )
    end

    def metric_labels(code:, category:, operation:, extra: {})
      labels = {
        'code' => code,
        'category' => category,
        'operation' => operation
      }
      (extra || {}).each_key do |key|
        name = key.to_s
        unless METRIC_LABEL_FIELDS.include?(name)
          raise ArgumentError, "invalid metric label: #{name}"
        end
      end
      (extra || {}).each { |key, value| labels[key.to_s] = value }
      labels
    end
  end
end
