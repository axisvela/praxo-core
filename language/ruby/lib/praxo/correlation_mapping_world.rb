require_relative 'correlation_support'

module Praxo
  module Correlation
    module MappingWorld
      module_function

      def MappingWorld.validate_observed(record, label)
        source_verified = Mapping.fetch_fallback(record, 'sourceVerified', 'source_verified')
        source_class = Mapping.fetch_fallback(record, 'sourceClass', 'source_class')
        evidence = Mapping.fetch_fallback(record, 'evidenceRef', 'evidence_ref')
        S.invalid!("#{label}: observed state requires sourceVerified") unless source_verified == true
        unless source_class == 'independent-observer'
          S.invalid!("#{label}: observed state requires independent-observer")
        end
        if !evidence.is_a?(Hash) || evidence.empty?
          S.invalid!("#{label}: observed state requires evidenceRef")
        end
        S.validate_ref!(evidence)
      end

      def map_ontovela_assertion(record)
        record = Mapping.record!(record, 'ONTOVELA StateAssertion')
        assertion_id = record['id']
        S.invalid!('ONTOVELA id required') unless assertion_id.is_a?(String)
        assertion_id = Mapping.text!(record, 'id')
        Mapping.text!(record, 'source')
        kind_key, state_kind = Mapping.snake_camel(record, 'state_kind', 'stateKind')
        S.invalid!('ONTOVELA stateKind required') unless state_kind.is_a?(String)
        state_kind = Mapping.text!(record, kind_key)
        unless Mapping::STATE_KINDS.include?(state_kind)
          S.invalid!('ONTOVELA stateKind not in frozen enum')
        end
        basis_key, basis_status = Mapping.snake_camel(record, 'basis_status', 'basisStatus')
        basis_status = 'ready' if basis_status.nil?
        unless Mapping::BASIS_STATUSES.include?(basis_status)
          S.invalid!('ONTOVELA basisStatus not in frozen enum')
        end
        if basis_status == 'ready' && !Mapping::REAL_BASIS.include?(state_kind)
          S.invalid!('ONTOVELA ready basis requires observed, reported or derived state')
        end
        MappingWorld.validate_observed(record, 'ONTOVELA assertion') if state_kind == 'observed'
        ref = Mapping.map_ref('ontovela', 'assertion', { 'id' => assertion_id }, false)
        result = { 'assertionRef' => ref, 'stateKind' => state_kind, 'basisStatus' => basis_status }
        evidence_key, evidence = Mapping.snake_camel(record, 'evidence_ref', 'evidenceRef')
        result['evidenceRef'] = S.validate_ref!(evidence, nil, true) unless evidence.nil?
        [%w[event_time eventTime eventTime], %w[system_time systemTime systemTime],
         %w[as_of asOf asOf], %w[as_known asKnown asKnown]].each do |snake, camel, out|
          _key, value = Mapping.snake_camel(record, snake, camel)
          next if value.nil?

          S.invalid!("ONTOVELA #{out} must be string") unless value.is_a?(String)
          result[out] = value
        end
        result
      end

      def map_ontovela_effect(record)
        record = Mapping.record!(record, 'ONTOVELA effect')
        effect_id = Mapping.fetch_fallback(record, 'effectId', 'effect_id')
        S.invalid!('ONTOVELA effectId must be string') unless effect_id.is_a?(String)
        effect_id = Mapping.text!(record, record.key?('effectId') ? 'effectId' : 'effect_id')
        kind_key, state_kind = Mapping.snake_camel(record, 'state_kind', 'stateKind')
        unless state_kind.is_a?(String)
          S.invalid!('ONTOVELA effect stateKind is required and must be in frozen enum')
        end
        state_kind = Mapping.text!(record, kind_key)
        unless Mapping::STATE_KINDS.include?(state_kind)
          S.invalid!('ONTOVELA effect stateKind is required and must be in frozen enum')
        end
        MappingWorld.validate_observed(record, 'ONTOVELA effect') if state_kind == 'observed'
        evidence_key, evidence = Mapping.snake_camel(record, 'evidence_ref', 'evidenceRef')
        S.invalid!('ONTOVELA effect requires evidenceRef') unless evidence.is_a?(Hash)
        effect_ref = Mapping.map_ref('ontovela', 'effect', { 'id' => effect_id }, false)
        assertion_id = record['assertionId'] || record['assertion_id'] || "effect:#{effect_id}"
        S.invalid!('ONTOVELA assertionId must be a string') unless assertion_id.is_a?(String)
        assertion_ref = Mapping.map_ref('ontovela', 'assertion', { 'id' => assertion_id }, false)
        result = {
          'effectRef' => effect_ref,
          'assertionRef' => assertion_ref,
          'stateKind' => state_kind,
          'evidenceRef' => S.validate_ref!(record[evidence_key], nil, true)
        }
        [%w[event_time eventTime eventTime],
         %w[system_time systemTime systemTime]].each do |snake, camel, out|
          _key, value = Mapping.snake_camel(record, snake, camel)
          next if value.nil?

          S.invalid!("ONTOVELA #{out} must be string") unless value.is_a?(String)
          result[out] = value
        end
        result
      end

      def map_kelivela_record(record)
        record = Mapping.record!(record, 'Kelivela record')
        kind = record['kind']
        if kind == 'sandbox'
          ref = Mapping.map_ref('kelivela', 'sandbox', { 'id' => Mapping.text!(record, 'id') })
        elsif kind == 'operation'
          ref = Mapping.map_ref('kelivela', 'operation', { 'id' => Mapping.text!(record, 'id') })
        else
          S.invalid!('unknown Kelivela mapping kind')
        end
        result = { 'ref' => ref }
        return result unless kind == 'operation'

        state = record.key?('state') ? record['state'] : nil
        unless state.nil?
          unless %w[queued running cancel_requested outcome_unknown succeeded failed
                    canceled].include?(state)
            S.invalid!('Kelivela operation state not in frozen enum')
          end
          result['state'] = state
        end
        stop_evidence = Mapping.fetch_fallback(record, 'stopEvidence', 'stop_evidence')
        unless stop_evidence.nil?
          unless stop_evidence.is_a?(String) && !stop_evidence.empty?
            S.invalid!('Kelivela stopEvidence must be non-empty string')
          end
          result['stopEvidence'] = stop_evidence
        end
        effect = Mapping.fetch_fallback(record, 'effectCertainty', 'effect_certainty')
        unless effect.nil?
          unless Mapping::EFFECT_CERTAINTIES.include?(effect)
            S.invalid!('Kelivela effectCertainty not in frozen enum')
          end
          result['effectCertainty'] = effect
        end
        if !state.nil? || !stop_evidence.nil? || !effect.nil?
          unless result.key?('effectCertainty')
            result['effectCertainty'] = if state == 'queued' ||
                                           (state == 'canceled' && stop_evidence == 'not_started')
                                          'not-started'
                                        elsif state == 'outcome_unknown'
                                          'unknown'
                                        elsif state == 'succeeded' &&
                                              Mapping.fetch_fallback(record, 'exitCode', 'exit_code') == 0
                                          'committed'
                                        else
                                          'unknown'
                                        end
          end
          if state == 'outcome_unknown'
            if result['effectCertainty'] != 'unknown'
              S.invalid!('Kelivela outcome_unknown requires unknown effect certainty')
            end
            result['outcomeUnknown'] = true
            result['retryAuthorized'] = false
          end
          result['retryAuthorized'] = false if result['effectCertainty'] == 'unknown'
        end
        result
      end
    end
  end
end
