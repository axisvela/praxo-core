require_relative 'correlation_support'

module Praxo
  module Correlation
    module Propagation
      PROPAGATION_KIND = 'praxo/correlation'
      PROPAGATION_VERSION = '0.5.0'
      MCP_META_KEY = 'praxo.correlation/0.5.0'
      OWN_RUN_SOURCE = 'praxo-core'
      MAX_ENVELOPE_BYTES = 4096
      MAX_TRACESTATE_BYTES = 512
      MAX_TRACESTATE_MEMBERS = 32
      MAX_PROPAGATION_CAUSAL_LINKS = 8
      MAX_WORKER_DOMAIN_REFS = 8
      TRACEPARENT_RE = /\A00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})\z/
      TRACESTATE_KEY_RE = /\A(?:[a-z][a-z0-9_*\/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})\z/
      TRACESTATE_VALUE_RE = /\A[\x20-\x2b\x2d-\x3c\x3e-\x7e]+\z/
      ENVELOPE_KEYS = %w[
        kind version runId rootRunId sessionId correlationRef sessionRef
        processRef checkpointRef domainRefs causalLinks
      ].freeze

      module_function

      def zero_hex?(value)
        value.each_char.all? { |ch| ch == '0' }
      end

      def validate_traceparent(value)
        unless value.is_a?(String) && value.length <= 55
          S.invalid!('traceparent must be a string of at most 55 characters')
        end
        match = TRACEPARENT_RE.match(value)
        S.invalid!('traceparent must be strict lowercase version 00') unless match
        trace_id, span_id, flags = match.captures
        S.invalid!('traceparent trace-id must not be all zero') if zero_hex?(trace_id)
        S.invalid!('traceparent parent-id must not be all zero') if zero_hex?(span_id)
        {
          'version' => '00',
          'traceId' => trace_id,
          'spanId' => span_id,
          'flags' => flags,
          'sampled' => (flags.to_i(16) & 1) == 1
        }
      end

      def format_traceparent(trace_id, span_id, flags = '01')
        unless trace_id.is_a?(String) && /\A[0-9a-f]{32}\z/.match?(trace_id)
          S.invalid!('trace-id must be 32 lowercase hex characters')
        end
        S.invalid!('trace-id must not be all zero') if zero_hex?(trace_id)
        unless span_id.is_a?(String) && /\A[0-9a-f]{16}\z/.match?(span_id)
          S.invalid!('span-id must be 16 lowercase hex characters')
        end
        S.invalid!('span-id must not be all zero') if zero_hex?(span_id)
        unless flags.is_a?(String) && /\A[0-9a-f]{2}\z/.match?(flags)
          S.invalid!('trace flags must be 2 lowercase hex characters')
        end
        value = "00-#{trace_id}-#{span_id}-#{flags}"
        validate_traceparent(value)
        value
      end

      def validate_tracestate(value)
        return [] if value.nil?
        S.invalid!('tracestate must be a string') unless value.is_a?(String)
        S.invalid!('tracestate contains control characters') if S.has_control?(value)
        S.invalid!('tracestate exceeds byte limit') if value.bytesize > MAX_TRACESTATE_BYTES
        S.invalid!('tracestate must not be empty when present') unless value.strip != ''
        members = value.split(',', -1)
        S.invalid!('tracestate exceeds member limit') if members.length > MAX_TRACESTATE_MEMBERS
        seen = {}
        parsed = []
        members.each do |member|
          text = member.strip
          S.invalid!("tracestate member missing '='") unless text.include?('=')
          key, val = text.split('=', 2)
          S.invalid!('tracestate key invalid') unless TRACESTATE_KEY_RE.match?(key)
          S.invalid!('duplicate tracestate key') if seen.key?(key)
          unless !val.empty? && TRACESTATE_VALUE_RE.match?(val) &&
                 !val.end_with?(' ') && !val.start_with?(' ')
            S.invalid!('tracestate value invalid')
          end
          seen[key] = true
          parsed << { 'key' => key, 'value' => val }
        end
        parsed
      end

      def normalize_tracestate(parsed)
        parsed.map { |item| "#{item['key']}=#{item['value']}" }.join(',')
      end

      def encode_observation(trace_id = nil, span_id = nil, flags = '01',
                             tracestate = nil, traceparent = nil)
        unless traceparent.nil?
          parsed = validate_traceparent(traceparent)
          unless trace_id.nil? && span_id.nil?
            S.invalid!('provide traceparent or trace_id/span_id, not both')
          end
          trace_id = parsed['traceId']
          span_id = parsed['spanId']
          flags = parsed['flags']
        end
        value = format_traceparent(trace_id, span_id, flags)
        headers = { 'traceparent' => value }
        unless tracestate.nil?
          parsed_state = validate_tracestate(tracestate)
          headers['tracestate'] = normalize_tracestate(parsed_state) unless parsed_state.empty?
        end
        headers
      end

      def decode_observation(headers)
        S.invalid!('headers must be an object') unless headers.is_a?(Hash)
        lowered = {}
        headers.each do |key, value|
          unless key.is_a?(String) && value.is_a?(String)
            S.invalid!('header names and values must be strings')
          end
          S.invalid!('header value contains control characters') if S.has_control?(value)
          lowered[key.downcase] = value
        end
        S.invalid!('traceparent header is required') unless lowered.key?('traceparent')
        parsed = validate_traceparent(lowered['traceparent'])
        tracestate_raw = lowered.key?('tracestate') ? lowered['tracestate'] : nil
        parsed_state = tracestate_raw.nil? ? [] : validate_tracestate(tracestate_raw)
        normalized = parsed_state.empty? ? nil : normalize_tracestate(parsed_state)
        {
          'traceId' => parsed['traceId'],
          'spanId' => parsed['spanId'],
          'flags' => parsed['flags'],
          'sampled' => parsed['sampled'],
          'tracestate' => normalized
        }
      end

      def encode_envelope(snapshot)
        validated = S.validate!(snapshot)
        unless validated.key?('runId') && validated.key?('rootRunId')
          S.invalid!('propagated snapshot requires runId and rootRunId')
        end
        envelope = {
          'kind' => PROPAGATION_KIND,
          'version' => PROPAGATION_VERSION,
          'runId' => validated['runId'],
          'rootRunId' => validated['rootRunId']
        }
        envelope['sessionId'] = validated['sessionId'] if validated.key?('sessionId')
        %w[correlationRef sessionRef processRef checkpointRef].each do |key|
          envelope[key] = S.project_ref(validated[key]) if validated.key?(key)
        end
        if validated.key?('domainRefs')
          if validated['domainRefs'].length > MAX_WORKER_DOMAIN_REFS
            S.invalid!('domainRefs exceeds propagation limit')
          end
          envelope['domainRefs'] = validated['domainRefs'].map { |ref| S.project_ref(ref) }
        end
        if validated.key?('causalLinks')
          if validated['causalLinks'].length > MAX_PROPAGATION_CAUSAL_LINKS
            S.invalid!('causalLinks exceeds propagation limit')
          end
          envelope['causalLinks'] = validated['causalLinks'].map do |link|
            { 'type' => link['type'], 'target' => S.project_ref(link['target']) }
          end
        end
        if S.byte_len(envelope) > MAX_ENVELOPE_BYTES
          S.invalid!('envelope exceeds byte budget')
        end
        envelope
      end

      def decode_envelope(value)
        S.invalid!('envelope must be an object') unless value.is_a?(Hash)
        S.invalid!('envelope contains unknown fields') unless (value.keys - ENVELOPE_KEYS).empty?
        unless value['kind'] == PROPAGATION_KIND && value['version'] == PROPAGATION_VERSION
          S.invalid!('envelope kind or version mismatch')
        end
        S.invalid!('envelope exceeds byte budget') if S.byte_len(value) > MAX_ENVELOPE_BYTES
        snapshot = {}
        %w[runId rootRunId sessionId].each do |key|
          snapshot[key] = value[key] if value.key?(key)
        end
        unless snapshot.key?('runId') && snapshot.key?('rootRunId')
          S.invalid!('envelope requires runId and rootRunId')
        end
        %w[correlationRef sessionRef processRef checkpointRef].each do |key|
          snapshot[key] = value[key] if value.key?(key)
        end
        [['domainRefs', MAX_WORKER_DOMAIN_REFS],
         ['causalLinks', MAX_PROPAGATION_CAUSAL_LINKS]].each do |key, limit|
          next unless value.key?(key)

          unless value[key].is_a?(Array) && value[key].length <= limit
            S.invalid!("envelope #{key} exceeds propagation limit")
          end
          snapshot[key] = value[key]
        end
        validated = S.validate!(snapshot, true)
        %w[correlationRef sessionRef processRef checkpointRef].each do |key|
          validated[key]['verified'] = false if validated.key?(key)
        end
        (validated['domainRefs'] || []).each { |ref| ref['verified'] = false }
        (validated['causalLinks'] || []).each { |link| link['target']['verified'] = false }
        validated
      end

      def encode_worker(snapshot)
        envelope = encode_envelope(snapshot)
        encoded = S.canonical_json(envelope)
        if encoded.bytesize > MAX_ENVELOPE_BYTES
          S.invalid!('worker envelope exceeds byte budget')
        end
        encoded
      end

      def decode_worker(payload)
        unless payload.is_a?(String)
          S.invalid!('worker payload must be a JSON string')
        end
        begin
          S.invalid!('worker envelope exceeds byte budget') if payload.bytesize > MAX_ENVELOPE_BYTES
          data = JSON.parse(payload)
        rescue JSON::ParserError, EncodingError
          S.invalid!('worker payload is not valid JSON')
        end
        decode_envelope(data)
      end

      def encode_mcp_meta(snapshot)
        { MCP_META_KEY => encode_envelope(snapshot) }
      end

      def decode_mcp_meta(meta)
        S.invalid!('MCP _meta must be an object') unless meta.is_a?(Hash)
        S.invalid!('MCP _meta missing correlation entry') unless meta.key?(MCP_META_KEY)
        decode_envelope(meta[MCP_META_KEY])
      end

      def adopt_context(incoming, local_run_id, session_id = nil, host_scope_ref = nil)
        incoming = S.validate!(incoming, true)
        S.invalid!('propagated context has no runId') unless incoming.key?('runId')
        run_id = S.valid_id!(local_run_id)
        S.invalid!('adopted runId must differ from propagated runId') if run_id == incoming['runId']
        result = { 'runId' => run_id, 'rootRunId' => run_id }
        if !session_id.nil?
          result['sessionId'] = session_id
        elsif incoming.key?('sessionId')
          result['sessionId'] = incoming['sessionId']
        end
        %w[correlationRef sessionRef processRef checkpointRef].each do |key|
          next unless incoming.key?(key)

          ref = S.project_ref(incoming[key])
          ref['verified'] = false
          result[key] = ref
        end
        unless host_scope_ref.nil?
          result['scopeRef'] = S.validate_ref!(host_scope_ref, ['scope'])
        end
        if incoming.key?('domainRefs')
          refs = incoming['domainRefs'].first(MAX_WORKER_DOMAIN_REFS).map do |ref|
            out = S.project_ref(ref)
            out['verified'] = false
            out
          end
          result['domainRefs'] = refs
        end
        links = (incoming['causalLinks'] || []).map do |link|
          target = S.project_ref(link['target'])
          target['verified'] = false
          { 'type' => link['type'], 'target' => target }
        end
        new_link = {
          'type' => 'links-run',
          'target' => {
            'source' => OWN_RUN_SOURCE, 'type' => 'run', 'id' => incoming['runId'],
            'verified' => false
          }
        }
        unless links.any? { |item| S.link_key(item) == S.link_key(new_link) }
          links << new_link
        end
        unless links.empty?
          S.invalid!('adopted causalLinks exceed snapshot limit') if links.length > S::MAX_CAUSAL_LINKS
          result['causalLinks'] = links
        end
        S.validate!(result)
      end

      def adopt_worker_context(payload, local_run_id, session_id = nil, host_scope_ref = nil)
        adopt_context(decode_worker(payload), local_run_id, session_id, host_scope_ref)
      end

      def adopt_mcp_context(meta, local_run_id, session_id = nil, host_scope_ref = nil)
        adopt_context(decode_mcp_meta(meta), local_run_id, session_id, host_scope_ref)
      end
    end
  end
end
