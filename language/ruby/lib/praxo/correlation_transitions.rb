require_relative 'correlation_support'

module Praxo
  module Correlation
    module Transitions
      HOST_KEYS = %w[scopeRef correlationRef sessionRef processRef].freeze
      OWN_RUN_SOURCE = 'praxo-core'

      module_function

      def start_run(parent, run_id, session_id = nil, host = nil)
        S.valid_id!(run_id)
        host ||= {}
        S.invalid!('host context contains non-host keys') unless S.object?(host)
        S.invalid!('host context contains non-host keys') unless (host.keys - HOST_KEYS).empty?
        host_refs = {}
        host.each do |key, val|
          host_refs[key] = S.validate_ref!(val, S::REF_FIELDS[key])
        end
        if parent.nil?
          result = { 'runId' => run_id, 'rootRunId' => run_id }
          result['sessionId'] = session_id unless session_id.nil?
        else
          p = S.copy_valid!(parent)
          S.invalid!('parent run has no runId') unless p.key?('runId')
          S.invalid!('spawn runId must differ from parent runId') if p['runId'] == run_id
          result = {
            'runId' => run_id,
            'rootRunId' => p['rootRunId'] || p['runId'],
            'parentRunId' => p['runId']
          }
          %w[scopeRef correlationRef processRef sessionRef].each do |key|
            result[key] = S.deep_copy(p[key]) if p.key?(key)
          end
          result['sessionId'] = p['sessionId'] if session_id.nil? && p.key?('sessionId')
          result['sessionId'] = session_id unless session_id.nil?
        end
        host_refs.each { |key, ref| result[key] = ref }
        S.validate!(result)
      end

      def start_action(snapshot, action_id)
        result = S.copy_valid!(snapshot)
        result['actionId'] = S.valid_id!(action_id)
        result.delete('attemptId')
        S.validate!(result)
      end

      def start_attempt(snapshot, attempt_id)
        result = S.copy_valid!(snapshot)
        S.invalid!('attempt requires actionId') unless result['actionId']
        attempt_id = S.valid_id!(attempt_id)
        S.invalid!('attemptId must be fresh per dispatch') if attempt_id == result['attemptId']
        result['attemptId'] = attempt_id
        S.validate!(result)
      end

      def authorize_retry(data)
        S.invalid!('retry input must be an object') unless S.object?(data)
        certainty = data['effectCertainty']
        S.invalid!('unknown effectCertainty') unless S::EFFECT_CERTAINTIES.include?(certainty)
        %w[idempotent hasIdempotencyKey reconciled effectConfirmedAbsent].each do |key|
          next unless data.key?(key)

          value = data[key]
          unless value == true || value == false
            S.invalid!("#{key} must be boolean")
          end
        end
        idempotent = data.key?('idempotent') ? data['idempotent'] : false
        has_key = data.key?('hasIdempotencyKey') ? data['hasIdempotencyKey'] : false
        reconciled = data.key?('reconciled') ? data['reconciled'] : false
        absent = data.key?('effectConfirmedAbsent') ? data['effectConfirmedAbsent'] : false
        return { 'allowRetry' => false, 'reason' => 'committed-effect' } if certainty == 'committed'
        if %w[not-started proven-no-effect].include?(certainty)
          return { 'allowRetry' => true, 'reason' => 'no-effect-evidence' }
        end
        if reconciled && absent
          return { 'allowRetry' => true, 'reason' => 'reconciled-absent' }
        end
        if idempotent && has_key
          return { 'allowRetry' => true, 'reason' => 'idempotency-key' }
        end

        { 'allowRetry' => false, 'reason' => 'unknown-effect-no-idempotency' }
      end

      def resume_run(previous, new_run_id, checkpoint_ref = nil, relation = 'resume-of',
                     host_scope_ref = nil)
        p = S.copy_valid!(previous)
        S.invalid!('previous run has no runId') unless p['runId']
        new_run_id = S.valid_id!(new_run_id)
        S.invalid!('resume must mint a new runId') if new_run_id == p['runId']
        unless %w[resume-of retry-of].include?(relation)
          S.invalid!('resume relation must be resume-of or retry-of')
        end
        result = { 'runId' => new_run_id, 'rootRunId' => new_run_id }
        links = [{
          'type' => relation,
          'target' => {
            'source' => OWN_RUN_SOURCE, 'type' => 'run', 'id' => p['runId'], 'verified' => true
          }
        }]
        unless checkpoint_ref.nil?
          cref = S.validate_ref!(checkpoint_ref, ['checkpoint'])
          result['checkpointRef'] = cref
          links << { 'type' => relation, 'target' => cref }
        end
        result['causalLinks'] = links
        %w[sessionId correlationRef processRef].each do |key|
          result[key] = S.deep_copy(p[key]) if p.key?(key)
        end
        unless host_scope_ref.nil?
          result['scopeRef'] = S.validate_ref!(host_scope_ref, ['scope'])
        end
        S.validate!(result)
      end

      def add_causal_link(snapshot, link, untrusted = false)
        result = S.copy_valid!(snapshot)
        item = S.validate_link!(link, untrusted)
        links = result['causalLinks'] || []
        key = S.link_key(item)
        return S.validate!(result) if links.any? { |existing| S.link_key(existing) == key }
        S.invalid!('causalLinks limit reached') if links.length >= S::MAX_CAUSAL_LINKS
        result['causalLinks'] = links + [item]
        S.validate!(result)
      end

      def add_domain_ref(snapshot, ref, untrusted = false)
        result = S.copy_valid!(snapshot)
        item = S.validate_ref!(ref, nil, untrusted)
        refs = result['domainRefs'] || []
        key = S.ref_key(item)
        refs.each_with_index do |existing, index|
          next unless S.ref_key(existing) == key

          refs[index] = existing.merge('verified' => existing['verified'] && item['verified'])
          result['domainRefs'] = refs
          return S.validate!(result)
        end
        S.invalid!('domainRefs limit reached') if refs.length >= S::MAX_DOMAIN_REFS
        result['domainRefs'] = refs + [item]
        S.validate!(result)
      end

      def merge_ref_pair(a, b)
        merged = S.deep_copy(b)
        merged['verified'] = a['verified'] == true && b['verified'] == true
        merged
      end

      def resolve_context(explicit, ambient, untrusted_explicit = false)
        if explicit.nil? && ambient.nil?
          S.invalid!('no context provided')
        end
        a = ambient.nil? ? nil : S.copy_valid!(ambient)
        e = explicit.nil? ? nil : S.validate!(explicit, untrusted_explicit)
        return S.deep_copy(a) if e.nil?
        return S.deep_copy(e) if a.nil?

        %w[runId rootRunId sessionId parentRunId].each do |key|
          if a[key] && e[key] && a[key] != e[key]
            S.conflict!("explicit and ambient disagree on #{key}")
          end
        end
        refs = %w[scopeRef correlationRef sessionRef processRef checkpointRef]
        refs.each do |key|
          if a.key?(key) && e.key?(key) && S.ref_key(a[key]) != S.ref_key(e[key])
            S.conflict!("explicit and ambient disagree on #{key}")
          end
        end
        merged = S.deep_copy(a)
        %w[runId rootRunId sessionId parentRunId].each do |key|
          merged[key] = e[key] if !merged.key?(key) && e.key?(key)
        end
        %w[actionId attemptId].each do |key|
          if e.key?(key)
            merged[key] = e[key]
          elsif a.key?(key)
            merged[key] = a[key]
          end
        end
        refs.each do |key|
          if a.key?(key) && e.key?(key)
            merged[key] = merge_ref_pair(a[key], e[key])
          elsif e.key?(key)
            merged[key] = S.deep_copy(e[key])
          end
        end
        domain_keys = {}
        (a['domainRefs'] || []).each { |ref| domain_keys[S.ref_key(ref)] = S.deep_copy(ref) }
        (e['domainRefs'] || []).each do |ref|
          key = S.ref_key(ref)
          if domain_keys.key?(key)
            domain_keys[key]['verified'] ||= ref['verified']
          else
            domain_keys[key] = S.deep_copy(ref)
          end
        end
        merged['domainRefs'] = domain_keys.values unless domain_keys.empty?
        links = {}
        ((a['causalLinks'] || []) + (e['causalLinks'] || [])).each do |link|
          links[S.link_key(link)] = S.deep_copy(link)
        end
        merged['causalLinks'] = links.values unless links.empty?
        S.validate!(merged)
      end

      def project(snapshot, include_scope_ref = false, include_domain_refs = false)
        snap = S.copy_valid!(snapshot)
        result = { 'specVersion' => S::SPEC_VERSION }
        S::STRING_FIELDS.each { |key| result[key] = snap[key] if snap.key?(key) }
        %w[correlationRef sessionRef processRef checkpointRef].each do |key|
          result[key] = S.project_ref(snap[key]) if snap.key?(key)
        end
        if include_scope_ref && snap.key?('scopeRef')
          result['scopeRef'] = S.project_ref(snap['scopeRef'])
        end
        if include_domain_refs && snap.key?('domainRefs')
          result['domainRefs'] = snap['domainRefs'].map { |ref| S.project_ref(ref) }
        end
        if snap.key?('causalLinks')
          result['causalLinks'] = snap['causalLinks'].map do |link|
            { 'type' => link['type'], 'target' => S.project_ref(link['target']) }
          end
        end
        result
      end
    end
  end
end
