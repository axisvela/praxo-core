require_relative 'correlation_support'

module Praxo
  module Correlation
    module Mapping
      PRODUCT_TYPES = {
        'nomivela' => {
          'registryAgent' => 'registryAgent', 'namespace' => 'namespace',
          'instance' => 'instance', 'evidence' => 'external'
        },
        'eidovela' => { 'verifiedContext' => 'principal' },
        'symbivela' => { 'approval' => 'approval', 'humanDecision' => 'humanDecision' },
        'rheovela' => { 'process' => 'process', 'event' => 'event' },
        'aegivela' => {
          'policyEvaluation' => 'policyEvaluation', 'policyDecision' => 'policyDecision',
          'approval' => 'approval', 'grant' => 'grant', 'evidence' => 'external'
        },
        'harmovela' => { 'envelope' => 'correlation', 'event' => 'event' },
        'kelivela' => { 'sandbox' => 'sandbox', 'operation' => 'operation' },
        'ontovela' => {
          'twin' => 'twin', 'assertion' => 'assertion', 'snapshot' => 'snapshot',
          'effect' => 'effect', 'receipt' => 'receipt'
        }
      }.freeze
      STATE_KINDS = %w[observed reported derived inferred predicted simulated].freeze
      BASIS_STATUSES = %w[ready stale unknown conflicted].freeze
      REAL_BASIS = %w[observed reported derived].freeze
      EFFECT_CERTAINTIES = %w[not-started proven-no-effect committed unknown].freeze

      module_function

      def text!(record, key, label = '')
        value = record[key]
        unless value.is_a?(String) && !value.empty? && value == value.strip && !S.has_control?(value)
          S.invalid!("#{label.empty? ? key : label} must be a non-empty trimmed string")
        end
        value
      end

      def record!(value, label)
        S.invalid!("#{label} must be an object") unless value.is_a?(Hash)
        value
      end

      def int!(record, key, minimum = 1)
        value = record[key]
        unless value.is_a?(Integer) && value >= minimum
          S.invalid!("#{key} must be an integer >= #{minimum}")
        end
        value
      end

      def bool!(record, key)
        value = record[key]
        S.invalid!("#{key} must be boolean") unless value == true || value == false
        value
      end

      def snake_camel(record, snake, camel)
        if record.key?(snake) && record.key?(camel) && record[snake] != record[camel]
          S.invalid!("conflicting #{snake}/#{camel} fields")
        end
        return [snake, record[snake]] if record.key?(snake)
        return [camel, record[camel]] if record.key?(camel)

        ['', nil]
      end

      def fetch_fallback(record, primary, fallback)
        return record[primary] if record.key?(primary)
        return record[fallback] if record.key?(fallback)

        nil
      end

      def map_ref(product, kind, record, trusted = false)
        mapping = PRODUCT_TYPES[product]
        S.invalid!("unknown product: #{product}") if mapping.nil?
        core_type = mapping[kind]
        S.invalid!("unknown #{product} mapping kind: #{kind}") if core_type.nil?
        record = record!(record, 'product record')
        ref = { 'source' => product, 'type' => core_type, 'id' => text!(record, 'id') }
        ref['version'] = text!(record, 'version') if record.key?('version')
        if record.key?('verified') && !(record['verified'] == true || record['verified'] == false)
          S.invalid!('verified must be boolean')
        end
        ref['verified'] = trusted ? record.fetch('verified', false) : false
        S.validate_ref!(ref, [core_type], !trusted)
      end

      def map_nomivela_evidence(record)
        record = record!(record, 'NOMIVELA evidence')
        source = text!(record, 'source', 'evidence source')
        correlation_id = text!(record, 'correlationId', 'evidence correlationId')
        evidence_id = record['id']
        evidence_id = "#{source}:#{correlation_id}" if evidence_id.nil? || evidence_id == false ||
                                                       evidence_id == ''
        S.invalid!('NOMIVELA evidence id must be a string') unless evidence_id.is_a?(String)
        payload = { 'id' => evidence_id }
        payload['version'] = record['version'] if record.key?('version')
        map_ref('nomivela', 'evidence', payload, false)
      end

      def validate_eidovela_instance(value)
        instance = record!(value, 'EIDOVELA instance')
        result = {}
        %w[instanceId agentId].each do |key|
          result[key] = text!(instance, key, "EIDOVELA instance #{key}")
        end
        result['state'] = text!(instance, 'state', 'EIDOVELA instance state')
        unless %w[pending active quarantined terminated expired].include?(result['state'])
          S.invalid!('EIDOVELA instance state not in frozen enum')
        end
        result['generation'] = int!(instance, 'generation')
        result['tokenable'] = bool!(instance, 'tokenable')
        %w[namespace workloadRegistrationId workloadId artifactDigest
           attestationRef leaseExpiresAt].each do |key|
          result[key] = text!(instance, key, "EIDOVELA instance #{key}") if instance.key?(key)
        end
        result
      end

      def map_eidovela_context(record, profile)
        record = record!(record, 'EIDOVELA verified context')
        unless %w[v2 v3].include?(profile)
          S.invalid!('EIDOVELA profile must be v2 or v3')
        end
        issuer = text!(record, 'issuer', 'EIDOVELA issuer')
        identity_type = record.key?('identityType') ? record['identityType'] : ''
        unless ['interactive', 'autonomous', 'digitalEmployee', ''].include?(identity_type)
          S.invalid!('EIDOVELA identityType not in frozen enum')
        end
        subject = record['subjectRef']
        subject_id = nil
        if subject.is_a?(Hash)
          subject_id = text!(subject, 'id', 'EIDOVELA subjectRef.id')
        elsif subject.is_a?(String)
          subject_id = text!(record, 'subjectRef', 'EIDOVELA subjectRef')
        elsif !subject.nil?
          S.invalid!('EIDOVELA subjectRef must be a string or object')
        end
        if profile == 'v3'
          S.invalid!('EIDOVELA v3 uses namespace, not legacy tenant_id') if record.key?('tenant_id')
          namespace = text!(record, 'namespace', 'EIDOVELA v3 namespace')
        else
          namespace = nil
        end
        if subject_id.nil?
          unless profile == 'v3' && identity_type == 'autonomous' &&
                 record['agentId'].is_a?(String)
            S.invalid!('EIDOVELA verified context requires subjectRef unless autonomous v3')
          end
        end
        result = { 'profile' => profile, 'issuer' => issuer, 'namespace' => namespace }
        unless subject_id.nil?
          composite_id = "#{issuer}:#{namespace.nil? ? '-' : namespace}:#{subject_id}"
          result['principalRef'] = map_ref('eidovela', 'verifiedContext', {
            'id' => composite_id, 'version' => profile,
            'verified' => record.fetch('verified', false)
          }, false)
        end
        %w[agentRef agentId registryClass authorityRootRef sponsorRef].each do |key|
          result[key] = text!(record, key, "EIDOVELA #{key}") if record.key?(key)
        end
        if record.key?('agentClass')
          agent_class = text!(record, 'agentClass', 'EIDOVELA agentClass')
          unless %w[twin service ephemeral].include?(agent_class)
            S.invalid!('EIDOVELA agentClass not in frozen enum')
          end
          result['agentClass'] = agent_class
        end
        if record.key?('identityType')
          result['identityType'] = identity_type
          if identity_type == 'autonomous' && record.key?('subjectRef')
            S.invalid!('EIDOVELA autonomous identity must not carry subjectRef')
          end
        end
        if record.key?('agentState')
          state = text!(record, 'agentState', 'EIDOVELA agentState')
          unless %w[draft registered approved active suspended retired].include?(state)
            S.invalid!('EIDOVELA agentState not in frozen enum')
          end
          result['agentState'] = state
        end
        if record.key?('identityState')
          state = text!(record, 'identityState', 'EIDOVELA identityState')
          unless %w[allocated bound active suspended revoked].include?(state)
            S.invalid!('EIDOVELA identityState not in frozen enum')
          end
          result['identityState'] = state
        end
        %w[agentEpoch identityEpoch].each do |key|
          result[key] = int!(record, key) if record.key?(key)
        end
        result['tokenable'] = bool!(record, 'tokenable') if record.key?('tokenable')
        result['instance'] = validate_eidovela_instance(record['instance']) if record.key?('instance')
        if profile == 'v2' && record.key?('tenant_id')
          raw = record['tenant_id']
          unless raw.is_a?(String) && raw.strip != ''
            S.invalid!('EIDOVELA raw tenant_id invalid')
          end
          result['rawTenantClaim'] = raw
        end
        result
      end

      def map_symbivela_record(record)
        record = record!(record, 'SYMBIVELA record')
        kind = record['kind']
        source_system = record.key?('source_system') ? record['source_system'] : nil
        if !source_system.nil? && !%w[aegivela symbivela].include?(source_system)
          S.invalid!('unknown SYMBIVELA source_system')
        end
        if kind == 'approval'
          source = source_system || 'symbivela'
          identifier = record['approval_id'] || record['id']
          if source == 'aegivela'
            identifier = record['source_ref'] || identifier
          elsif !record['source_ref'].nil?
            identifier = text!(record, 'source_ref', 'SYMBIVELA source_ref')
          end
          payload = { 'id' => identifier }
          payload['version'] = record['version'] if record.key?('version')
          return map_ref(source, 'approval', payload)
        end
        if kind == 'humanDecision'
          identifier = record['decision_id'] || record['id']
          payload = { 'id' => identifier }
          payload['version'] = record['version'] if record.key?('version')
          ref = map_ref('symbivela', 'humanDecision', payload)
          if record.key?('context_digest')
            return { 'ref' => ref,
                     'contextDigest' => text!(record, 'context_digest', 'SYMBIVELA context_digest') }
          end
          return ref
        end
        S.invalid!('unknown SYMBIVELA mapping kind')
      end

      def map_rheovela_record(record)
        record = record!(record, 'RHEOVELA record')
        kind = record['kind']
        if %w[process workItem work_item].include?(kind)
          identifier = record['stream_id'] || record['work_item_id'] || record['id']
          ref = map_ref('rheovela', 'process', { 'id' => identifier })
          S.invalid!('RHEOVELA wall_time typo') if record.key?('wal_time')
          lamport = fetch_fallback(record, 'lamport', 'lamport_clock')
          if !lamport.nil? && !(lamport.is_a?(Integer) && lamport >= 0)
            S.invalid!('RHEOVELA lamport must be a non-negative integer')
          end
          lease = record.key?('lease') ? record['lease'] : nil
          unless lease.nil?
            lease = record!(lease, 'RHEOVELA lease')
            if lease.key?('token') && !lease['token'].is_a?(String)
              S.invalid!('RHEOVELA lease token must be string')
            end
            if lease.key?('fencingToken') && !lease['fencingToken'].is_a?(String)
              S.invalid!('RHEOVELA fencingToken must be string')
            end
            if lease.key?('fencing_token') && !lease['fencing_token'].is_a?(String)
              S.invalid!('RHEOVELA fencing_token must be string')
            end
          end
          result = { 'ref' => ref, 'orderingAuthority' => 'rheovela' }
          if %w[workItem work_item].include?(kind)
            result['workItemId'] = if record.key?('work_item_id')
                                     text!(record, 'work_item_id', 'RHEOVELA work_item_id')
                                   else
                                     text!(record, 'id', 'RHEOVELA id')
                                   end
          end
          return result
        end
        if kind == 'event'
          ref = map_ref('rheovela', 'event', { 'id' => text!(record, 'id') })
          result = { 'ref' => ref, 'orderingAuthority' => 'rheovela' }
          if record.key?('stream_id')
            result['streamId'] = text!(record, 'stream_id', 'RHEOVELA stream_id')
          end
          if record.key?('lamport_clock') || record.key?('lamport')
            lamport = fetch_fallback(record, 'lamport_clock', 'lamport')
            unless lamport.is_a?(Integer) && lamport >= 0
              S.invalid!('RHEOVELA lamport_clock must be a non-negative integer')
            end
            result['lamportClock'] = lamport
          end
          if record.key?('wall_time')
            result['wallTime'] = text!(record, 'wall_time', 'RHEOVELA wall_time')
          end
          return result
        end
        S.invalid!('unknown RHEOVELA mapping kind')
      end

      def map_aegivela_record(record)
        record = record!(record, 'AEGIVELA record')
        kind = text!(record, 'kind')
        unless %w[policyEvaluation policyDecision approval grant evidence].include?(kind)
          S.invalid!('unknown AEGIVELA mapping kind')
        end
        [%w[trace_id traceId], %w[evaluation_id evaluationId]].each do |snake, camel|
          if record.key?(snake) && record.key?(camel) && record[snake] != record[camel]
            S.invalid!("conflicting AEGIVELA #{snake}/#{camel}")
          end
        end
        text!(record, 'trace_id', 'AEGIVELA trace_id') if record.key?('trace_id')
        text!(record, 'traceId', 'AEGIVELA traceId') if record.key?('traceId')
        identifier = if kind == 'policyEvaluation'
                       record['evaluationId'] || record['evaluation_id'] || record['id']
                     else
                       record['decisionId'] || record['id']
                     end
        payload = { 'id' => identifier }
        payload['version'] = record['version'] if record.key?('version')
        result = { 'ref' => map_ref('aegivela', kind, payload) }
        evaluation_id = record['policyEvaluationId'] || record['evaluationId'] ||
                        record['evaluation_id']
        if kind == 'policyDecision' && !evaluation_id.nil?
          result['evaluationRef'] = map_ref('aegivela', 'policyEvaluation', { 'id' => evaluation_id })
        end
        result
      end

      def map_harmovela_envelope(record)
        record = record!(record, 'Harmovela envelope')
        envelope_id = text!(record, 'id')
        text!(record, 'source')
        event_ref = map_ref('harmovela', 'event', { 'id' => envelope_id })
        result = { 'eventRef' => event_ref, 'causalLinks' => [] }
        if record.key?('correlation_id')
          result['correlationRef'] = {
            'source' => 'harmovela', 'type' => 'correlation',
            'id' => text!(record, 'correlation_id'), 'verified' => false
          }
        end
        if record.key?('causation_id')
          result['causalLinks'] << {
            'type' => 'triggered-by',
            'target' => {
              'source' => 'harmovela', 'type' => 'event',
              'id' => text!(record, 'causation_id'), 'verified' => false
            }
          }
        end
        %w[target topic session_id conversation_id task_id parent_task_id].each do |key|
          result[key] = text!(record, key, "Harmovela #{key}") if record.key?(key)
        end
        if record.key?('delivery')
          delivery = record!(record['delivery'], 'Harmovela delivery')
          if delivery.key?('mode') && !%w[best_effort at_least_once replayable].include?(delivery['mode'])
            S.invalid!('Harmovela delivery.mode not in frozen enum')
          end
          if delivery.key?('sequence') &&
             !(delivery['sequence'].is_a?(Integer) && delivery['sequence'] >= 0)
            S.invalid!('Harmovela delivery.sequence must be non-negative integer')
          end
          text!(delivery, 'cursor', 'Harmovela delivery.cursor') if delivery.key?('cursor')
          if delivery.key?('ack') && !(delivery['ack'] == true || delivery['ack'] == false)
            S.invalid!('Harmovela delivery.ack must be boolean')
          end
        end
        if record.key?('source_trust')
          unless %w[verified attested unverified signed].include?(record['source_trust'])
            S.invalid!('Harmovela source_trust not in frozen enum')
          end
          result['sourceTrust'] = record['source_trust']
        end
        if record.key?('evidence_chain')
          chain = record['evidence_chain']
          S.invalid!('Harmovela evidence_chain must be array') unless chain.is_a?(Array)
          result['evidenceChain'] = chain.map do |item|
            item = record!(item, 'Harmovela evidence_chain item')
            {
              'source' => text!(item, 'source', 'Harmovela evidence source'),
              'id' => text!(item, 'id', 'Harmovela evidence id')
            }
          end
        end
        result
      end
    end
  end
end
