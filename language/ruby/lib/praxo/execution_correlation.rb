module Praxo
  class ExecutionCorrelation
    CORRELATION_KEY = :praxo_execution_correlation
    SPEC_VERSION = '0.5.0'
    ERROR_INVALID = 'AGENT_CORRELATION_INVALID'
    ERROR_CONFLICT = 'AGENT_CORRELATION_CONFLICT'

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

    def self.error_code(error)
      error.is_a?(Praxo::Error) ? error.code : ''
    end

    def self.canonical_json(value)
      Praxo::Correlation::Support.canonical_json(value)
    end

    def self.validate(value, untrusted = false)
      Praxo::Correlation::Support.validate!(value, untrusted)
    end

    def self.validate_snapshot(value, untrusted = false)
      Praxo::Correlation::Support.validate!(value, untrusted)
    end

    def self.validate_ref(value, expected_types = nil, untrusted = false)
      Praxo::Correlation::Support.validate_ref!(value, expected_types, untrusted)
    end

    def self.validate_link(value, untrusted = false)
      Praxo::Correlation::Support.validate_link!(value, untrusted)
    end

    def self.project_ref(value)
      Praxo::Correlation::Support.project_ref(value)
    end

    def self.start_run(parent, run_id, session_id = nil, host = nil)
      Praxo::Correlation::Transitions.start_run(parent, run_id, session_id, host)
    end

    def self.start_action(snapshot, action_id)
      Praxo::Correlation::Transitions.start_action(snapshot, action_id)
    end

    def self.start_attempt(snapshot, attempt_id)
      Praxo::Correlation::Transitions.start_attempt(snapshot, attempt_id)
    end

    def self.authorize_retry(data)
      Praxo::Correlation::Transitions.authorize_retry(data)
    end

    def self.resume_run(previous, new_run_id, checkpoint_ref = nil,
                        relation = 'resume-of', host_scope_ref = nil)
      Praxo::Correlation::Transitions.resume_run(
        previous, new_run_id, checkpoint_ref, relation, host_scope_ref
      )
    end

    def self.add_causal_link(snapshot, link, untrusted = false)
      Praxo::Correlation::Transitions.add_causal_link(snapshot, link, untrusted)
    end

    def self.add_domain_ref(snapshot, ref, untrusted = false)
      Praxo::Correlation::Transitions.add_domain_ref(snapshot, ref, untrusted)
    end

    def self.resolve_context(explicit, ambient, untrusted_explicit = false)
      Praxo::Correlation::Transitions.resolve_context(
        explicit, ambient, untrusted_explicit
      )
    end

    def self.project(snapshot, include_scope_ref = false, include_domain_refs = false)
      Praxo::Correlation::Transitions.project(
        snapshot, include_scope_ref, include_domain_refs
      )
    end

    def self.validate_traceparent(value)
      Praxo::Correlation::Propagation.validate_traceparent(value)
    end

    def self.format_traceparent(trace_id, span_id, flags = '01')
      Praxo::Correlation::Propagation.format_traceparent(trace_id, span_id, flags)
    end

    def self.validate_tracestate(value)
      Praxo::Correlation::Propagation.validate_tracestate(value)
    end

    def self.encode_observation(trace_id = nil, span_id = nil, flags = '01',
                                tracestate = nil, traceparent = nil)
      Praxo::Correlation::Propagation.encode_observation(
        trace_id, span_id, flags, tracestate, traceparent
      )
    end

    def self.decode_observation(headers)
      Praxo::Correlation::Propagation.decode_observation(headers)
    end

    def self.encode_envelope(snapshot)
      Praxo::Correlation::Propagation.encode_envelope(snapshot)
    end

    def self.decode_envelope(value)
      Praxo::Correlation::Propagation.decode_envelope(value)
    end

    def self.encode_worker(snapshot)
      Praxo::Correlation::Propagation.encode_worker(snapshot)
    end

    def self.decode_worker(payload)
      Praxo::Correlation::Propagation.decode_worker(payload)
    end

    def self.encode_mcp_meta(snapshot)
      Praxo::Correlation::Propagation.encode_mcp_meta(snapshot)
    end

    def self.decode_mcp_meta(meta)
      Praxo::Correlation::Propagation.decode_mcp_meta(meta)
    end

    def self.adopt_context(incoming, local_run_id, session_id = nil, host_scope_ref = nil)
      Praxo::Correlation::Propagation.adopt_context(
        incoming, local_run_id, session_id, host_scope_ref
      )
    end

    def self.adopt_worker_context(payload, local_run_id, session_id = nil, host_scope_ref = nil)
      Praxo::Correlation::Propagation.adopt_worker_context(
        payload, local_run_id, session_id, host_scope_ref
      )
    end

    def self.adopt_mcp_context(meta, local_run_id, session_id = nil, host_scope_ref = nil)
      Praxo::Correlation::Propagation.adopt_mcp_context(
        meta, local_run_id, session_id, host_scope_ref
      )
    end

    def self.map_ref(product, kind, record, trusted = false)
      Praxo::Correlation::Mapping.map_ref(product, kind, record, trusted)
    end

    def self.map_nomivela_evidence(record)
      Praxo::Correlation::Mapping.map_nomivela_evidence(record)
    end

    def self.map_eidovela_context(record, profile)
      Praxo::Correlation::Mapping.map_eidovela_context(record, profile)
    end

    def self.map_symbivela_record(record)
      Praxo::Correlation::Mapping.map_symbivela_record(record)
    end

    def self.map_rheovela_record(record)
      Praxo::Correlation::Mapping.map_rheovela_record(record)
    end

    def self.map_aegivela_record(record)
      Praxo::Correlation::Mapping.map_aegivela_record(record)
    end

    def self.map_harmovela_envelope(record)
      Praxo::Correlation::Mapping.map_harmovela_envelope(record)
    end

    def self.map_ontovela_assertion(record)
      Praxo::Correlation::MappingWorld.map_ontovela_assertion(record)
    end

    def self.map_ontovela_effect(record)
      Praxo::Correlation::MappingWorld.map_ontovela_effect(record)
    end

    def self.map_kelivela_record(record)
      Praxo::Correlation::MappingWorld.map_kelivela_record(record)
    end
  end
end
