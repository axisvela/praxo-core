module Praxo
  module Correlation
    module Support
      SPEC_VERSION = '0.5.0'
      INVALID_CODE = 'AGENT_CORRELATION_INVALID'
      CONFLICT_CODE = 'AGENT_CORRELATION_CONFLICT'
      SOURCE_RE = /\A[a-z0-9][a-z0-9._-]{0,63}\z/
      REF_TYPE_RE = /\A[a-z][a-zA-Z0-9]{0,63}\z/
      ID_RE = /\A[A-Za-z0-9._:-]{1,128}\z/
      MAX_ID_LENGTH = 128
      MAX_SNAPSHOT_BYTES = 4096
      MAX_DOMAIN_REFS = 32
      MAX_CAUSAL_LINKS = 16
      MAX_REF_ID_LENGTH = 256
      MAX_REF_VERSION_LENGTH = 64
      REF_KEYS = %w[source type id version verified].freeze
      REF_TYPES = %w[
        scope correlation session process checkpoint run event namespace
        registryAgent principal instance policyEvaluation policyDecision approval
        grant humanDecision effect receipt operation twin assertion snapshot
        sandbox external
      ].freeze
      SNAPSHOT_FIELDS = %w[
        runId rootRunId parentRunId actionId attemptId sessionId
        scopeRef correlationRef sessionRef processRef checkpointRef
        domainRefs causalLinks
      ].freeze
      STRING_FIELDS = %w[runId rootRunId parentRunId actionId attemptId sessionId].freeze
      REF_FIELDS = {
        'scopeRef' => ['scope'],
        'correlationRef' => ['correlation'],
        'sessionRef' => ['session'],
        'processRef' => ['process'],
        'checkpointRef' => ['checkpoint']
      }.freeze
      CAUSAL_EDGES = {
        'triggered-by' => %w[event operation process],
        'retry-of' => %w[run operation],
        'resume-of' => %w[run checkpoint],
        'compensates' => %w[effect operation],
        'authorized-by' => %w[policyDecision],
        'approved-by' => %w[approval],
        'human-decided-by' => %w[humanDecision],
        'evaluated-by' => %w[policyEvaluation],
        'observes' => %w[effect receipt assertion],
        'links-run' => %w[run]
      }.freeze
      EFFECT_CERTAINTIES = %w[not-started proven-no-effect committed unknown].freeze

      module_function

      def invalid!(detail = '')
        raise Praxo::Error.new(INVALID_CODE, detail.empty? ? INVALID_CODE : detail)
      end

      def conflict!(detail = '')
        raise Praxo::Error.new(CONFLICT_CODE, detail.empty? ? CONFLICT_CODE : detail)
      end

      def object?(value)
        value.is_a?(Hash)
      end

      def deep_copy(value)
        case value
        when Hash then value.each_with_object({}) { |(k, v), out| out[k] = deep_copy(v) }
        when Array then value.map { |item| deep_copy(item) }
        when String then value.dup
        else value
        end
      end

      def canonical_json(value)
        JSON.generate(canonical_value(value))
      end

      def canonical_value(value)
        case value
        when Hash
          value.keys.sort.each_with_object({}) { |key, out| out[key] = canonical_value(value[key]) }
        when Array then value.map { |item| canonical_value(item) }
        else value
        end
      end

      def byte_len(value)
        text = value.is_a?(String) ? value : canonical_json(value)
        text.bytesize
      end

      def has_control?(value)
        value.each_codepoint.any? { |code| code < 32 || code == 127 }
      end

      def valid_id!(value)
        unless value.is_a?(String) && !value.empty? && value == value.strip
          invalid!('id must be a non-empty trimmed string')
        end
        if value.length > MAX_ID_LENGTH || has_control?(value)
          invalid!('id exceeds length or contains control characters')
        end
        invalid!('id format rejected') unless ID_RE.match?(value)
        value
      end

      def valid_session_id!(value)
        if !value.is_a?(String) || value.empty? || value.length > MAX_ID_LENGTH ||
           value != value.strip || has_control?(value)
          invalid!('sessionId invalid')
        end
        value
      end

      def ref_key(ref)
        [ref['source'], ref['type'], ref['id'], ref['version']]
      end

      def link_key(link)
        [link['type'], ref_key(link['target'])]
      end

      def validate_ref!(value, expected_types = nil, untrusted = false)
        invalid!('ref must be an object') unless object?(value)
        invalid!('ref contains unknown fields') unless (value.keys - REF_KEYS).empty?
        source = value['source']
        rtype = value['type']
        rid = value['id']
        invalid!('ref source invalid') unless source.is_a?(String) && SOURCE_RE.match?(source)
        unless rtype.is_a?(String) && REF_TYPES.include?(rtype) && REF_TYPE_RE.match?(rtype)
          invalid!('ref type not in frozen enum')
        end
        if expected_types && !expected_types.include?(rtype)
          invalid!('ref type not allowed for this field or edge')
        end
        unless rid.is_a?(String) && !rid.empty? && rid == rid.strip &&
               rid.length <= MAX_REF_ID_LENGTH && !has_control?(rid)
          invalid!('ref id invalid')
        end
        result = { 'source' => source, 'type' => rtype, 'id' => rid }
        if value.key?('version')
          version = value['version']
          unless version.is_a?(String) && !version.empty? &&
                 version.length <= MAX_REF_VERSION_LENGTH && !has_control?(version)
            invalid!('ref version invalid')
          end
          result['version'] = version
        end
        verified = value.key?('verified') ? value['verified'] : false
        invalid!('ref verified must be a boolean') unless verified == true || verified == false
        result['verified'] = untrusted ? false : verified
        result
      end

      def project_ref(ref)
        result = { 'source' => ref['source'], 'type' => ref['type'], 'id' => ref['id'] }
        result['version'] = ref['version'] if ref.key?('version')
        result
      end

      def validate_link!(value, untrusted = false)
        invalid!('causal link must have exactly type and target') unless object?(value) &&
                                                                        value.keys.sort == %w[target type]
        ltype = value['type']
        edges = CAUSAL_EDGES
        invalid!('causal edge type not in frozen enum') unless ltype.is_a?(String) && edges.key?(ltype)
        target = validate_ref!(value['target'], edges[ltype], untrusted)
        { 'type' => ltype, 'target' => target }
      end

      def validate!(value, untrusted = false)
        invalid!('snapshot must be an object') unless object?(value)
        invalid!('snapshot contains unknown fields') unless (value.keys - SNAPSHOT_FIELDS).empty?
        result = {}
        STRING_FIELDS.each do |key|
          next unless value.key?(key)

          item = value[key]
          result[key] = key == 'sessionId' ? valid_session_id!(item) : valid_id!(item)
        end
        if result.key?('runId') && result.key?('parentRunId') &&
           result['runId'] == result['parentRunId']
          invalid!('run cannot be its own parent')
        end
        REF_FIELDS.each do |key, allowed_types|
          next unless value.key?(key)

          invalid!("#{key} must be omitted when absent, not null") if value[key].nil?
          result[key] = validate_ref!(value[key], allowed_types, untrusted)
        end
        if value.key?('domainRefs')
          raw = value['domainRefs']
          invalid!('domainRefs exceeds limit') unless raw.is_a?(Array) && raw.length <= MAX_DOMAIN_REFS
          merged = {}
          raw.each do |item|
            ref = validate_ref!(item, nil, untrusted)
            key = ref_key(ref)
            merged[key] = ref unless merged.key?(key)
          end
          result['domainRefs'] = merged.values unless merged.empty?
        end
        if value.key?('causalLinks')
          raw = value['causalLinks']
          invalid!('causalLinks exceeds limit') unless raw.is_a?(Array) && raw.length <= MAX_CAUSAL_LINKS
          merged = {}
          raw.each do |item|
            link = validate_link!(item, untrusted)
            key = link_key(link)
            merged[key] = link unless merged.key?(key)
          end
          result['causalLinks'] = merged.values unless merged.empty?
        end
        invalid!('snapshot exceeds byte budget') if byte_len(result) > MAX_SNAPSHOT_BYTES
        deep_copy(result)
      end

      def copy_valid!(snapshot)
        deep_copy(validate!(snapshot))
      end
    end
    S = Support
  end
end
