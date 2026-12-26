module praxo_contract04_config_preflight
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error
  use praxo_interfaces, only: model, tool, policy, registry
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_error
  use praxo_contract04_json, only: contract04_serialize_node, contract04_optional_text, contract04_json_int
  use praxo_contract04_config_types
  use praxo_contract04_config_support, only: fail_one, append_string, in_strings
  implicit none
  private
  public :: preflight_plan, run_preflight
  type :: plan_mcp_item
    character(:), allocatable :: id, path_label
    type(contract04_mcp_plan) :: plan
  end type

  type :: plan_ext_item
    type(contract04_extension_plan) :: plan
  end type

  type :: preflight_plan
    integer :: max_steps = 8
    character(:), allocatable :: adapter, model_name, base_url, credential_env
    integer(int64) :: timeout_ms = 0
    class(model), pointer :: model => null()
    class(policy), pointer :: gate => null()
    logical :: require_policy = .false.
    character(:), allocatable :: scope(:)
    type(registry), pointer :: tools => null()
    type(plan_mcp_item), allocatable :: mcp(:)
    type(plan_ext_item), allocatable :: ext(:)
    type(contract04_extension_installer) :: installer
  end type
contains
  subroutine append_mcp(items, item)
    type(plan_mcp_item), allocatable, intent(inout) :: items(:)
    type(plan_mcp_item), intent(in) :: item
    type(plan_mcp_item), allocatable :: expanded(:)
    integer :: count
    count = size(items)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = items
    expanded(count + 1) = item
    call move_alloc(expanded, items)
  end subroutine

  subroutine append_ext(items, item)
    type(plan_ext_item), allocatable, intent(inout) :: items(:)
    type(plan_ext_item), intent(in) :: item
    type(plan_ext_item), allocatable :: expanded(:)
    integer :: count
    count = size(items)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = items
    expanded(count + 1) = item
    call move_alloc(expanded, items)
  end subroutine

  subroutine run_preflight(doc, bindings, host_allow_no_policy, plan, report, error)
    type(json_document), intent(in) :: doc
    type(contract04_bindings), intent(in) :: bindings
    logical, intent(in) :: host_allow_no_policy
    type(preflight_plan), intent(out) :: plan
    type(contract04_report), intent(inout) :: report
    type(contract04_error), intent(out) :: error
    type(sdk_error) :: bind_error
    type(contract04_model_hints) :: hints
    type(contract04_extension_plan) :: ext_plan
    class(model), pointer :: bound_model
    class(tool), pointer :: bound_tool
    class(policy), pointer :: bound_policy
    character(:), allocatable :: text, config_text
    character(:), allocatable :: declared_names(:)
    integer, allocatable :: children(:), names_children(:)
    integer :: i, node, agent, governance, policy_node, model_node, tools_node, scope_node
    integer :: limits_node, child, cred, timeout_node
    logical :: required, supported, verified, ok_int
    integer(int64) :: int_value
    allocate(character(len=1) :: plan%scope(0))
    allocate(plan%mcp(0))
    allocate(plan%ext(0))
    allocate(character(len=1) :: declared_names(0))
    error%failed = .false.
    error%primary_code = ''
    allocate(error%diagnostics(0))
    plan%installer = bindings%extensions
    agent = json_get(doc, 1, 'agent')
    governance = json_get(doc, agent, 'governance')
    limits_node = json_get(doc, agent, 'limits')
    plan%max_steps = 8
    if (limits_node > 0) then
      child = json_get(doc, limits_node, 'maxSteps')
      if (child > 0) then
        call contract04_json_int(doc, child, 1_int64, 2147483647_int64, int_value, ok_int)
        if (ok_int) plan%max_steps = int(int_value)
      end if
    end if
    node = json_get(doc, 1, 'mcpServers')
    if (json_kind(doc, node) == 'A') then
      children = json_children(doc, node)
      do i = 1, size(children)
        child = children(i)
        call plan_mcp_server(doc, child, bindings, plan%mcp, report, error, i)
        if (error%failed) return
      end do
    end if
    child = json_get(doc, agent, 'requirements')
    if (json_kind(doc, child) == 'A') then
      children = json_children(doc, child)
      do i = 1, size(children)
        if (json_kind(doc, children(i)) /= 'S') cycle
        text = json_text(doc, children(i))
        if (associated(bindings%supports_capability)) then
          call bindings%supports_capability(bindings%ctx, text, supported)
        else
          supported = in_strings(text, bindings%capabilities)
        end if
        if (.not. supported) then
          call fail_one(error, 'semantics', 'CONFIG_CAPABILITY_UNSUPPORTED', &
            'agent.requirements', 'mandatory capability is unsupported')
          return
        end if
      end do
    end if
    node = json_get(doc, 1, 'extensions')
    if (json_kind(doc, node) == 'A') then
      children = json_children(doc, node)
      do i = 1, size(children)
        child = children(i)
        text = contract04_optional_text(doc, child, 'id')
        required = .true.
        node = json_get(doc, child, 'required')
        if (node > 0) then
          if (json_kind(doc, node) == 'F') required = .false.
        end if
        if (associated(bindings%supports_extension)) then
          call bindings%supports_extension(bindings%ctx, text, supported)
        else
          supported = .true.
        end if
        if (.not. supported) then
          if (required) then
            call fail_one(error, 'semantics', 'CONFIG_EXTENSION_UNSUPPORTED', &
              'extensions', 'required extension is unsupported')
            return
          end if
          call append_string(report%skipped_extensions, text)
          cycle
        end if
        if (.not. installer_complete(bindings%extensions)) then
          call fail_one(error, 'binding', 'CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', &
            'extensions', 'extension lifecycle is incomplete')
          return
        end if
        node = json_get(doc, child, 'config')
        if (node > 0) then
          config_text = contract04_serialize_node(doc, node)
        else
          config_text = '{}'
        end if
        bind_error%code = ''
        call bindings%extensions%plan(bindings%extensions%ctx, text, config_text, &
          ext_plan, bind_error)
        if (bind_error%failed() .or. len_trim(ext_plan%id) == 0) then
          if (required) then
            call fail_one(error, 'semantics', 'CONFIG_EXTENSION_UNSUPPORTED', &
              'extensions', 'extension plan unavailable')
            return
          end if
          call append_string(report%skipped_extensions, text)
          cycle
        end if
        if (ext_plan%id /= text) then
          call fail_one(error, 'binding', 'CONFIG_EXTENSION_UNRESOLVED', &
            'extensions', 'extension plan identity mismatch')
          return
        end if
        verified = .false.
        bind_error%code = ''
        call bindings%extensions%verify(bindings%extensions%ctx, ext_plan, verified, bind_error)
        if (bind_error%failed() .or. .not. verified) then
          call fail_one(error, 'binding', 'CONFIG_EXTENSION_UNRESOLVED', &
            'extensions', 'extension verification failed')
          return
        end if
        call append_ext(plan%ext, plan_ext_item(ext_plan))
      end do
    end if
    tools_node = json_get(doc, agent, 'tools')
    allocate(plan%tools)
    if (json_kind(doc, tools_node) == 'A') then
      children = json_children(doc, tools_node)
      do i = 1, size(children)
        child = children(i)
        text = contract04_optional_text(doc, child, 'name')
        call append_string(declared_names, text)
        if (.not. associated(bindings%tool)) then
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'agent.tools', 'tool binding unavailable')
          return
        end if
        bind_error%code = ''
        bound_tool => null()
        call bindings%tool(bindings%ctx, text, &
          contract04_optional_text(doc, child, 'binding'), bound_tool, bind_error)
        if (bind_error%failed() .or. .not. associated(bound_tool)) then
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'agent.tools', 'tool binding rejected')
          return
        end if
        if (bound_tool%spec%name /= text) then
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'agent.tools', 'tool binding identity mismatch')
          return
        end if
        call plan%tools%register(bound_tool, bind_error)
        if (bind_error%failed()) then
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'agent.tools', 'tool registration failed')
          return
        end if
      end do
    end if
    policy_node = json_get(doc, governance, 'policy')
    if (json_kind(doc, policy_node) == 'O') then
      text = contract04_optional_text(doc, policy_node, 'mode')
      if (text == 'required') then
        if (.not. associated(bindings%policy)) then
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'agent.governance.policy', 'policy binding unavailable')
          return
        end if
        bind_error%code = ''
        bound_policy => null()
        call bindings%policy(bindings%ctx, &
          contract04_optional_text(doc, policy_node, 'binding'), bound_policy, bind_error)
        if (bind_error%failed() .or. .not. associated(bound_policy)) then
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'agent.governance.policy', 'policy binding rejected')
          return
        end if
        plan%gate => bound_policy
        plan%require_policy = .true.
      else if (.not. host_allow_no_policy) then
        call fail_one(error, 'semantics', 'CONFIG_POLICY_NOT_PERMITTED', &
          'agent.governance.policy.mode', 'no-policy mode requires trusted host opt-in')
        return
      end if
    end if
    model_node = json_get(doc, agent, 'model')
    hints%base_url = contract04_optional_text(doc, model_node, 'baseUrl')
    cred = json_get(doc, model_node, 'credentials')
    hints%credential_env = contract04_optional_text(doc, cred, 'apiKeyEnv')
    hints%timeout_ms = 0
    timeout_node = json_get(doc, model_node, 'timeoutMs')
    if (timeout_node > 0) then
      call contract04_json_int(doc, timeout_node, 1_int64, 2147483647_int64, int_value, ok_int)
      if (ok_int) hints%timeout_ms = int_value
    end if
    if (.not. associated(bindings%model)) then
      call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
        'agent.model', 'model binding unavailable')
      return
    end if
    bind_error%code = ''
    bound_model => null()
    call bindings%model(bindings%ctx, contract04_optional_text(doc, model_node, 'adapter'), &
      contract04_optional_text(doc, model_node, 'model'), hints, bound_model, bind_error)
    if (bind_error%failed() .or. .not. associated(bound_model)) then
      call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
        'agent.model', 'model binding rejected')
      return
    end if
    plan%model => bound_model
    scope_node = json_get(doc, governance, 'toolScope')
    text = contract04_optional_text(doc, scope_node, 'mode')
    deallocate(plan%scope)
    allocate(character(len=1) :: plan%scope(0))
    if (text == 'named') then
      node = json_get(doc, scope_node, 'names')
      if (json_kind(doc, node) == 'A') then
        names_children = json_children(doc, node)
        do i = 1, size(names_children)
          call append_string(plan%scope, json_text(doc, names_children(i)))
        end do
      end if
    else if (text == 'all-registered') then
      do i = 1, size(declared_names)
        call append_string(plan%scope, declared_names(i))
      end do
    end if
  end subroutine

  logical function installer_complete(installer) result(complete)
    type(contract04_extension_installer), intent(in) :: installer
    complete = associated(installer%plan) .and. associated(installer%verify) .and. &
      associated(installer%install) .and. associated(installer%activate) .and. &
      associated(installer%cleanup)
  end function

  subroutine plan_mcp_server(doc, server, bindings, items, report, error, index)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: server, index
    type(contract04_bindings), intent(in) :: bindings
    type(plan_mcp_item), allocatable, intent(inout) :: items(:)
    type(contract04_report), intent(inout) :: report
    type(contract04_error), intent(out) :: error
    type(sdk_error) :: bind_error
    type(contract04_mcp_plan) :: mcp_plan
    type(plan_mcp_item) :: item
    character(:), allocatable :: id, binding_id, text
    character(len=64) :: path_label_local
    integer, allocatable :: children(:)
    integer :: i, node
    logical :: required, absent, cap_ok
    id = contract04_optional_text(doc, server, 'id')
    binding_id = contract04_optional_text(doc, server, 'binding')
    required = .true.
    node = json_get(doc, server, 'required')
    if (node > 0) then
      if (json_kind(doc, node) == 'F') required = .false.
    end if
    absent = .false.
    if (associated(bindings%mcp_planner)) then
      bind_error%code = ''
      call bindings%mcp_planner(bindings%ctx, id, binding_id, mcp_plan, bind_error)
      if (bind_error%failed()) then
        if (bind_error%code == 'MCP_ABSENT') then
          absent = .true.
        else
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'mcpServers', 'MCP binding planner failed')
          return
        end if
      end if
    else
      absent = .true.
    end if
    if (absent) then
      if (required) then
        call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
          'mcpServers', 'required MCP binding is unresolved')
        return
      end if
      call append_string(report%skipped_mcp_servers, id)
      return
    end if
    if (len_trim(mcp_plan%binding%id) == 0 .or. &
        mcp_plan%binding%id /= id .or. mcp_plan%binding%binding /= binding_id) then
      call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
        'mcpServers', 'MCP binding identity mismatch')
      return
    end if
    node = json_get(doc, server, 'capabilities')
    if (json_kind(doc, node) == 'A') then
      children = json_children(doc, node)
      do i = 1, size(children)
        if (json_kind(doc, children(i)) /= 'S') cycle
        text = json_text(doc, children(i))
        cap_ok = .false.
        if (allocated(mcp_plan%binding%capabilities)) then
          do node = 1, size(mcp_plan%binding%capabilities)
            if (mcp_plan%binding%capabilities(node) == text) cap_ok = .true.
          end do
        end if
        if (.not. cap_ok) then
          call fail_one(error, 'binding', 'CONFIG_BINDING_UNRESOLVED', &
            'mcpServers.capabilities', 'MCP capability binding mismatch')
          return
        end if
      end do
    end if
    item%id = id
    write(path_label_local, '(a,i0)') 'mcpServers[', index
    item%path_label = path_label_local
    item%plan = mcp_plan
    call append_mcp(items, item)
    call append_string(report%mcp_servers, id)
  end subroutine
end module praxo_contract04_config_preflight
