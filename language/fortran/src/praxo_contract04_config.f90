module praxo_contract04_config
  use iso_fortran_env, only: int64, real64
  use praxo_types, only: sdk_error, run_result, session
  use praxo_interfaces, only: model, tool, policy, registry
  use praxo_agent, only: agent_options, run_agent
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_error
  use praxo_contract04_json, only: C04_SPEC_VERSION, C04_MAX_INPUT, &
    contract04_parse_document, contract04_serialize_node, &
    contract04_optional_text, contract04_json_int
  use praxo_contract04_validate, only: contract04_validate_document
  use praxo_contract04_sha256, only: contract04_sha256_hex
  use praxo_contract04_config_types
  use praxo_contract04_config_lifecycle, only: contract04_now_ms, &
    contract04_release_entries, contract04_handle_close, contract04_handle_release, &
    contract04_handle_dispose
  use praxo_contract04_config_support, only: fail_one, fail_list, fail_with_cleanup, append_cleanup, append_string
  use praxo_contract04_config_preflight, only: preflight_plan, run_preflight
  implicit none
  private
  public :: contract04_default_bindings, contract04_assemble
  public :: contract04_handle_run, contract04_legacy_030_load
  public :: contract04_handle_close, contract04_handle_release, contract04_handle_dispose
  public :: contract04_now_ms
contains
  function contract04_default_bindings() result(bindings)
    type(contract04_bindings) :: bindings
    allocate(character(len=27) :: bindings%capabilities(1))
    bindings%capabilities(1) = 'final-tool-reauthorization'
  end function

  subroutine contract04_assemble(raw, bindings, handle, error, host_allow_no_policy, &
      installed_contract, open_timeout_ms, cleanup_timeout_ms)
    character(*), intent(in) :: raw
    type(contract04_bindings), intent(in) :: bindings
    type(contract04_assembly_handle), intent(out) :: handle
    type(contract04_error), intent(out) :: error
    logical, intent(in), optional :: host_allow_no_policy
    character(*), intent(in), optional :: installed_contract
    integer, intent(in), optional :: open_timeout_ms, cleanup_timeout_ms
    type(json_document) :: doc
    type(preflight_plan) :: plan
    type(contract04_cleanup_entry) :: entry
    type(contract04_cleanup_entry), allocatable :: entries(:)
    type(sdk_error) :: call_error
    character(:), allocatable :: code, version, expected, revision, serialized
    integer :: open_ms, cleanup_ms, i, handle_value
    logical :: allow_no_policy, ok
    real(real64) :: started, elapsed
    allow_no_policy = .false.
    if (present(host_allow_no_policy)) allow_no_policy = host_allow_no_policy
    open_ms = 5000
    cleanup_ms = 1000
    if (present(open_timeout_ms)) open_ms = open_timeout_ms
    if (present(cleanup_timeout_ms)) cleanup_ms = cleanup_timeout_ms
    error%failed = .false.
    error%primary_code = ''
    allocate(error%diagnostics(0))
    allocate(error%cleanup(0))
    handle%assembled = .false.
    handle%closed = .false.
    handle%cleanup_done = .false.
    allocate(character(len=1) :: handle%report%extensions(0))
    allocate(character(len=1) :: handle%report%skipped_extensions(0))
    allocate(character(len=1) :: handle%report%mcp_servers(0))
    allocate(character(len=1) :: handle%report%skipped_mcp_servers(0))
    if (open_ms <= 0 .or. cleanup_ms <= 0) then
      call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', '', &
        'candidate preparation bounds are unavailable')
      return
    end if
    if (len(raw) > C04_MAX_INPUT) then
      call fail_one(error, 'parse', 'CONFIG_JSON_TOO_LARGE', '', 'input limit exceeded')
      return
    end if
    revision = contract04_sha256_hex(raw)
    handle%report%revision = revision
    call contract04_parse_document(raw, doc, ok, code)
    if (.not. ok) then
      call fail_one(error, 'parse', code, '', 'configuration parse failed')
      return
    end if
    block
      type(contract04_diagnostic), allocatable :: diagnostics(:)
      call contract04_validate_document(doc, allow_no_policy, C04_SPEC_VERSION, diagnostics)
      if (size(diagnostics) > 0) then
        call fail_list(error, diagnostics)
        return
      end if
    end block
    expected = C04_SPEC_VERSION
    if (present(installed_contract)) then
      if (len_trim(installed_contract) > 0) expected = installed_contract
    end if
    version = contract04_optional_text(doc, 1, 'contractVersion')
    if (expected /= C04_SPEC_VERSION .or. version /= expected) then
      call fail_one(error, 'semantics', 'CONFIG_CONTRACT_UNSUPPORTED', &
        'contractVersion', 'execution contract is not supported')
      return
    end if
    call run_preflight(doc, bindings, allow_no_policy, plan, handle%report, error)
    if (error%failed) return
    allocate(entries(0))
    do i = 1, size(plan%mcp)
      if (plan%mcp(i)%plan%binding%borrowed) cycle
      if (.not. associated(plan%mcp(i)%plan%open)) cycle
      entry = contract04_cleanup_entry()
      entry%kind = C04_CLEANUP_MCP
      entry%active = .true.
      entry%mcp = plan%mcp(i)%plan
      entry%path_label = plan%mcp(i)%path_label
      call append_cleanup(entries, entry)
      started = contract04_now_ms()
      call plan%mcp(i)%plan%open(plan%mcp(i)%plan%open_ctx, handle_value, call_error)
      elapsed = contract04_now_ms() - started
      entries(size(entries))%handle = handle_value
      if (handle_value /= 0) entries(size(entries))%has_resource = .true.
      if (call_error%failed() .or. handle_value == 0) then
        call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
          plan%mcp(i)%path_label, 'candidate resource preparation failed')
        call fail_with_cleanup(error, entries, cleanup_ms)
        return
      end if
      if (elapsed > real(open_ms, real64)) then
        entries(size(entries))%forced_incomplete = .true.
        call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
          plan%mcp(i)%path_label, 'candidate resource preparation timed out')
        call fail_with_cleanup(error, entries, cleanup_ms)
        return
      end if
    end do
    do i = 1, size(plan%ext)
      entry = contract04_cleanup_entry()
      entry%kind = C04_CLEANUP_EXTENSION
      entry%active = .true.
      entry%installer = plan%installer
      entry%ext_plan = plan%ext(i)%plan
      entry%path_label = 'extensions'
      call append_cleanup(entries, entry)
      call plan%installer%install(plan%installer%ctx, plan%ext(i)%plan, handle_value, call_error)
      entries(size(entries))%handle = handle_value
      if (handle_value /= 0) entries(size(entries))%has_resource = .true.
      if (call_error%failed() .or. handle_value == 0) then
        call fail_one(error, 'binding', 'CONFIG_EXTENSION_UNRESOLVED', &
          'extensions', 'extension installation failed')
        call fail_with_cleanup(error, entries, cleanup_ms)
        return
      end if
      call_error%code = ''
      call plan%installer%activate(plan%installer%ctx, handle_value, call_error)
      if (call_error%failed()) then
        call fail_one(error, 'binding', 'CONFIG_EXTENSION_UNRESOLVED', &
          'extensions', 'extension activation failed')
        call fail_with_cleanup(error, entries, cleanup_ms)
        return
      end if
      call append_string(handle%report%extensions, plan%ext(i)%plan%id)
    end do
    handle%assembled = .true.
    handle%model => plan%model
    handle%gate => plan%gate
    handle%require_policy = plan%require_policy
    handle%tools => plan%tools
    if (allocated(plan%scope)) handle%scope = plan%scope
    handle%max_steps = plan%max_steps
    handle%cleanup_timeout_ms = cleanup_ms
    call move_alloc(entries, handle%cleanup_entries)
    serialized = contract04_serialize_node(doc, 1)
    handle%definition_digest = contract04_sha256_hex(serialized)
  end subroutine

  subroutine contract04_handle_run(handle, state, prompt, result, error)
    type(contract04_assembly_handle), intent(inout) :: handle
    type(session), intent(in) :: state
    character(*), intent(in) :: prompt
    type(run_result), intent(out) :: result
    type(sdk_error), intent(out) :: error
    type(agent_options) :: options
    error%code = ''
    if (.not. handle%assembled .or. handle%closed) then
      error%code = 'AGENT_INVALID_OPTIONS'
      error%message = 'contract04 assembly handle is closed'
      return
    end if
    options = agent_options()
    options%provider => handle%model
    options%tools => handle%tools
    if (associated(handle%gate)) then
      options%gate => handle%gate
      options%require_policy = handle%require_policy
    end if
    options%max_steps = handle%max_steps
    if (allocated(handle%scope)) then
      if (size(handle%scope) > 0) then
        options%allowed_tools = handle%scope
      else
        allocate(character(len=1) :: options%allowed_tools(0))
      end if
    end if
    call run_agent(options, state, prompt, 'contract04-run', result, error)
  end subroutine

  subroutine contract04_legacy_030_load(raw, bindings, diagnostics, ok)
    character(*), intent(in) :: raw
    type(contract04_bindings), intent(in) :: bindings
    type(contract04_diagnostic), allocatable, intent(out) :: diagnostics(:)
    logical, intent(out) :: ok
    type(json_document) :: doc
    type(sdk_error) :: bind_error
    type(contract04_model_hints) :: hints
    class(model), pointer :: bound_model
    character(:), allocatable :: code, adapter, model_name
    integer :: agent, model_node
    ok = .false.
    call contract04_parse_document(raw, doc, ok, code)
    if (.not. ok) then
      allocate(diagnostics(1))
      diagnostics(1)%stage = 'parse'
      diagnostics(1)%code = code
      diagnostics(1)%path = ''
      diagnostics(1)%message = 'configuration parse failed'
      return
    end if
    call contract04_validate_document(doc, .false., '0.3.0', diagnostics)
    ok = .false.
    if (size(diagnostics) > 0) return
    agent = json_get(doc, 1, 'agent')
    model_node = json_get(doc, agent, 'model')
    adapter = contract04_optional_text(doc, model_node, 'adapter')
    model_name = contract04_optional_text(doc, model_node, 'model')
    if (.not. associated(bindings%model)) then
      allocate(diagnostics(1))
      diagnostics(1)%stage = 'binding'
      diagnostics(1)%code = 'CONFIG_BINDING_UNRESOLVED'
      diagnostics(1)%path = 'agent.model'
      diagnostics(1)%message = 'legacy model binding unavailable'
      return
    end if
    bind_error%code = ''
    bound_model => null()
    call bindings%model(bindings%ctx, adapter, model_name, hints, bound_model, bind_error)
    if (bind_error%failed() .or. .not. associated(bound_model)) then
      allocate(diagnostics(1))
      diagnostics(1)%stage = 'binding'
      diagnostics(1)%code = 'CONFIG_BINDING_UNRESOLVED'
      diagnostics(1)%path = 'agent.model'
      diagnostics(1)%message = 'legacy model binding rejected'
      return
    end if
    ok = .true.
  end subroutine
end module praxo_contract04_config
