defmodule Praxo.ExecutionCorrelation do
  @moduledoc """
  Read-only execution correlation snapshot and SPEC 0.5.0 correlation profile.
  """

  alias Praxo.Correlation.{Mapping, Model, Propagation, Transitions}

  defstruct run_id: "", root_run_id: "", parent_run_id: "", session_id: ""

  def current do
    Process.get(:praxo_execution_correlation)
  end

  def spec_version, do: Model.spec_version()
  def invalid_code, do: Model.invalid_code()
  def conflict_code, do: Model.conflict_code()
  def propagation_kind, do: Model.propagation_kind()
  def propagation_version, do: Model.propagation_version()
  def mcp_meta_key, do: Model.mcp_meta_key()
  def ref_types, do: Model.ref_types()
  def causal_edges, do: Model.causal_edges()
  def product_types, do: Mapping.product_types()

  def error_code(%Praxo.Error{code: code}), do: code
  def error_code({:error, %Praxo.Error{code: code}}), do: code
  def error_code(code) when is_binary(code), do: code
  def error_code(_), do: ""

  def canonical_json(value), do: Model.canonical_json(value)
  def validate_id(value), do: wrap(fn -> Model.valid_id!(value) end)
  def validate_ref(ref), do: wrap(fn -> Model.validate_ref!(ref) end)
  def validate_ref(ref, expected_types), do: wrap(fn -> Model.validate_ref!(ref, expected_types) end)
  def validate_ref(ref, expected_types, untrusted), do: wrap(fn -> Model.validate_ref!(ref, expected_types, untrusted) end)
  def project_ref(ref), do: wrap(fn -> Model.project_ref(ref) end)
  def validate_snapshot(snapshot), do: wrap(fn -> Model.validate_snapshot!(snapshot) end)
  def validate_snapshot(snapshot, untrusted), do: wrap(fn -> Model.validate_snapshot!(snapshot, untrusted) end)
  def validate_snapshot_untrusted(snapshot), do: wrap(fn -> Model.validate_snapshot!(snapshot, true) end)
  def validate_link(link), do: wrap(fn -> Model.validate_link!(link) end)
  def validate_link(link, untrusted), do: wrap(fn -> Model.validate_link!(link, untrusted) end)
  def validate_traceparent(value), do: wrap(fn -> Propagation.validate_traceparent(value) end)
  def format_traceparent(trace_id, span_id), do: wrap(fn -> Propagation.format_traceparent(trace_id, span_id) end)
  def format_traceparent(trace_id, span_id, flags), do: wrap(fn -> Propagation.format_traceparent(trace_id, span_id, flags) end)
  def validate_tracestate(value), do: wrap(fn -> Propagation.validate_tracestate(value) end)

  def start_run(parent, run_id), do: wrap(fn -> Transitions.start_run(parent, run_id) end)

  def start_run(parent, run_id, options) when is_list(options) or is_map(options) do
    session_id = option(options, "session_id", :session_id)
    host = option(options, "host", :host)

    wrap(fn ->
      Transitions.start_run(parent, run_id, session_id, host || %{})
    end)
  end

  def start_run(parent, run_id, session_id) do
    wrap(fn -> Transitions.start_run(parent, run_id, session_id, %{}) end)
  end

  def start_run(parent, run_id, session_id, host) do
    wrap(fn -> Transitions.start_run(parent, run_id, session_id, host) end)
  end

  def start_action(snapshot, action_id), do: wrap(fn -> Transitions.start_action(snapshot, action_id) end)
  def start_attempt(snapshot, attempt_id), do: wrap(fn -> Transitions.start_attempt(snapshot, attempt_id) end)
  def authorize_retry(input), do: wrap(fn -> Transitions.authorize_retry(input) end)
  def resume_run(previous, new_run_id), do: wrap(fn -> Transitions.resume_run(previous, new_run_id) end)

  def resume_run(previous, new_run_id, options) when is_list(options) do
    checkpoint_ref = Keyword.get(options, :checkpoint_ref)
    relation = Keyword.get(options, :relation, "resume-of")
    host_scope_ref = Keyword.get(options, :host_scope_ref)
    wrap(fn -> Transitions.resume_run(previous, new_run_id, checkpoint_ref, relation, host_scope_ref) end)
  end

  def resume_run(previous, new_run_id, checkpoint_ref) do
    wrap(fn -> Transitions.resume_run(previous, new_run_id, checkpoint_ref) end)
  end

  def resume_run(previous, new_run_id, checkpoint_ref, relation) do
    wrap(fn -> Transitions.resume_run(previous, new_run_id, checkpoint_ref, relation) end)
  end

  def resume_run(previous, new_run_id, checkpoint_ref, relation, host_scope_ref) do
    wrap(fn ->
      Transitions.resume_run(previous, new_run_id, checkpoint_ref, relation, host_scope_ref)
    end)
  end

  def add_causal_link(snapshot, link), do: wrap(fn -> Transitions.add_causal_link(snapshot, link) end)
  def add_causal_link(snapshot, link, untrusted), do: wrap(fn -> Transitions.add_causal_link(snapshot, link, untrusted) end)
  def add_domain_ref(snapshot, ref), do: wrap(fn -> Transitions.add_domain_ref(snapshot, ref) end)
  def add_domain_ref(snapshot, ref, untrusted), do: wrap(fn -> Transitions.add_domain_ref(snapshot, ref, untrusted) end)
  def resolve_context(explicit, ambient), do: wrap(fn -> Transitions.resolve_context(explicit, ambient) end)

  def resolve_context(explicit, ambient, untrusted_explicit) do
    wrap(fn -> Transitions.resolve_context(explicit, ambient, untrusted_explicit) end)
  end

  def project(snapshot), do: wrap(fn -> Transitions.project(snapshot) end)

  def project(snapshot, options) when is_list(options) or is_map(options) do
    include_scope = option(options, "include_scope_ref", :include_scope_ref) || false
    include_refs = option(options, "include_domain_refs", :include_domain_refs) || false
    wrap(fn -> Transitions.project(snapshot, include_scope, include_refs) end)
  end

  def project(snapshot, include_scope_ref), do: wrap(fn -> Transitions.project(snapshot, include_scope_ref) end)
  def project(snapshot, include_scope_ref, include_domain_refs), do: wrap(fn -> Transitions.project(snapshot, include_scope_ref, include_domain_refs) end)

  def encode_observation(options) when is_list(options) do
    map = Map.new(options, fn {key, value} -> {to_string(key), value} end)
    wrap(fn -> Propagation.encode_observation(map) end)
  end

  def encode_observation(options) when is_map(options) do
    wrap(fn -> Propagation.encode_observation(options) end)
  end

  def encode_observation(trace_id, span_id), do: encode_observation(%{"trace_id" => trace_id, "span_id" => span_id})

  def encode_observation(trace_id, span_id, flags) do
    encode_observation(%{"trace_id" => trace_id, "span_id" => span_id, "flags" => flags})
  end

  def encode_observation(trace_id, span_id, flags, tracestate) do
    encode_observation(%{"trace_id" => trace_id, "span_id" => span_id, "flags" => flags, "tracestate" => tracestate})
  end

  def decode_observation(headers), do: wrap(fn -> Propagation.decode_observation(headers) end)
  def encode_envelope(snapshot), do: wrap(fn -> Propagation.encode_envelope(snapshot) end)
  def decode_envelope(envelope), do: wrap(fn -> Propagation.decode_envelope(envelope) end)
  def encode_worker(snapshot), do: wrap(fn -> Propagation.encode_worker(snapshot) end)
  def decode_worker(payload), do: wrap(fn -> Propagation.decode_worker(payload) end)
  def encode_mcp_meta(snapshot), do: wrap(fn -> Propagation.encode_mcp_meta(snapshot) end)
  def decode_mcp_meta(meta), do: wrap(fn -> Propagation.decode_mcp_meta(meta) end)
  def adopt_context(incoming, local_run_id), do: wrap(fn -> Propagation.adopt_context(incoming, local_run_id) end)
  def adopt_context(incoming, local_run_id, session_id), do: wrap(fn -> Propagation.adopt_context(incoming, local_run_id, session_id) end)
  def adopt_context(incoming, local_run_id, session_id, host_scope_ref), do: wrap(fn -> Propagation.adopt_context(incoming, local_run_id, session_id, host_scope_ref) end)
  def adopt_worker_context(payload, local_run_id), do: wrap(fn -> Propagation.adopt_worker_context(payload, local_run_id) end)
  def adopt_worker_context(payload, local_run_id, session_id), do: wrap(fn -> Propagation.adopt_worker_context(payload, local_run_id, session_id) end)
  def adopt_worker_context(payload, local_run_id, session_id, host_scope_ref), do: wrap(fn -> Propagation.adopt_worker_context(payload, local_run_id, session_id, host_scope_ref) end)
  def adopt_mcp_context(meta, local_run_id), do: wrap(fn -> Propagation.adopt_mcp_context(meta, local_run_id) end)
  def adopt_mcp_context(meta, local_run_id, session_id), do: wrap(fn -> Propagation.adopt_mcp_context(meta, local_run_id, session_id) end)
  def adopt_mcp_context(meta, local_run_id, session_id, host_scope_ref), do: wrap(fn -> Propagation.adopt_mcp_context(meta, local_run_id, session_id, host_scope_ref) end)

  def map_ref(product, kind, record), do: wrap(fn -> Mapping.map_ref(product, kind, record) end)
  def map_ref(product, kind, record, trusted), do: wrap(fn -> Mapping.map_ref(product, kind, record, trusted) end)
  def map_nomivela_evidence(record), do: wrap(fn -> Mapping.map_nomivela_evidence(record) end)
  def map_eidovela_context(record, profile), do: wrap(fn -> Mapping.map_eidovela_context(record, profile) end)
  def map_symbivela_record(record), do: wrap(fn -> Mapping.map_symbivela_record(record) end)
  def map_rheovela_record(record), do: wrap(fn -> Mapping.map_rheovela_record(record) end)
  def map_aegivela_record(record), do: wrap(fn -> Mapping.map_aegivela_record(record) end)
  def map_harmovela_envelope(record), do: wrap(fn -> Mapping.map_harmovela_envelope(record) end)
  def map_ontovela_assertion(record), do: wrap(fn -> Mapping.map_ontovela_assertion(record) end)
  def map_ontovela_effect(record), do: wrap(fn -> Mapping.map_ontovela_effect(record) end)
  def map_kelivela_record(record), do: wrap(fn -> Mapping.map_kelivela_record(record) end)

  defp wrap(fun) do
    try do
      {:ok, fun.()}
    rescue
      error in Praxo.Error -> {:error, error}
    end
  end

  defp option(options, string_key, atom_key) when is_map(options) do
    cond do
      Map.has_key?(options, string_key) -> options[string_key]
      Map.has_key?(options, atom_key) -> options[atom_key]
      true -> nil
    end
  end

  defp option(options, _string_key, atom_key) when is_list(options) do
    Keyword.get(options, atom_key)
  end
end
