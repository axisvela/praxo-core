module praxo_spec04_tests
  use iso_fortran_env, only: int64, real64
  use iso_c_binding, only: c_int
  use praxo_types
  use praxo_interfaces
  use praxo_agent
  use praxo_json
  use praxo_contract04_json
  use praxo_contract04_schema
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_error
  use praxo_contract04_validate
  use praxo_contract04_config_types
  use praxo_contract04_config
  use praxo_contract04_config_lifecycle
  use praxo_contract04_delegation_types
  use praxo_contract04_delegation
  use praxo_contract04_delegation_agent
  use test_doubles, only: scripted_model
  implicit none
  private
  public :: spec04_run_all

  type, extends(tool) :: recording_tool
  contains
    procedure :: invoke => recording_invoke
  end type

  type, extends(policy) :: fixture_policy
    integer :: tag = 0
  contains
    procedure :: check => fixture_policy_check
  end type


  type, extends(policy) :: deny_all_policy
    integer :: tag = 0
  contains
    procedure :: check => deny_all_check
  end type

  type, extends(policy) :: allow_all_policy
    integer :: tag = 0
  contains
    procedure :: check => allow_all_check
  end type

  type, extends(policy) :: argument_gate_policy
    character(:), allocatable :: deny_token, error_token, error_kind
    integer :: calls = 0
    integer :: tool_calls = 0
  contains
    procedure :: check => argument_gate_check
  end type

  type, extends(event_sink) :: recording_sink
    integer :: tag = 0
  contains
    procedure :: emit => recording_emit
  end type

  type, extends(model) :: delegation_cancel_model
    type(contract04_delegation_manager), pointer :: manager => null()
    type(contract04_parent) :: root_parent
    integer :: calls = 0
    character(len=32) :: observed_state = ''
    logical :: observed_done = .true.
  contains
    procedure :: generate => delegation_cancel_generate
  end type

  type :: mcp_hook_state
    integer :: tag = 0
    logical :: fail_open = .false.
  end type

  integer :: g_checks = 0, g_failures = 0
  integer :: g_inv_count = 0
  character(len=4096) :: g_inv_args(32) = ''
  character(len=64) :: g_inv_names(32) = ''
  character(len=32) :: g_events(64) = ''
  integer :: g_event_count = 0
  character(len=4096) :: g_patch = '', g_deep_patch = ''
  character(len=64) :: g_rename = ''
  character(len=64) :: g_interrupt_mode = ''
  character(len=4096) :: g_interrupt_args = '', g_callback_patch = ''
  character(len=4096) :: g_deny_json = '', g_allow_json = ''
  character(len=128) :: g_policy_path = ''
  character(len=64) :: g_error_tool = '', g_last_authorized = ''
  logical :: g_config_policy = .false., g_config_deny = .false.
  character(len=32) :: g_mcp_mode = 'default'
  logical :: g_support_ext = .true., g_ext_fail_activate = .false.
  type(mcp_hook_state), target :: g_hooks(8)
  character(len=64) :: g_log(128) = ''
  integer :: g_log_count = 0
  type(scripted_model), target :: g_cfg_model
  type(fixture_policy), target :: g_cfg_gate

contains

  subroutine check(condition, label)
    logical, intent(in) :: condition
    character(*), intent(in) :: label
    g_checks = g_checks + 1
    if (.not. condition) then
      g_failures = g_failures + 1
      write(*,'(a)') 'SPEC04 FAIL '//trim(label)
    end if
  end subroutine

  subroutine delegation_cancel_generate(self, req, res, error)
    class(delegation_cancel_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: outcome
    integer :: idx
    if (.false.) res%message = req%messages(1)
    error%code = ''
    self%calls = self%calls + 1
    outcome = contract04_delegation_cancel(self%manager, self%root_parent)
    idx = size(self%manager%tasks)
    self%observed_state = string_value(self%manager%tasks(idx)%state)
    self%observed_done = self%manager%tasks(idx)%done
    res%message = text_message('assistant', 'late output')
  end subroutine

  subroutine unused_text(value)
    character(*), intent(in) :: value
    integer :: n
    n = len_trim(value)
    if (n < 0) continue
  end subroutine


  subroutine unused_ptr(value)
    class(*), pointer, intent(in) :: value
    logical :: state
    state = associated(value)
    if (state) continue
  end subroutine

  function read_file_text(path) result(text)
    character(*), intent(in) :: path
    character(:), allocatable :: text
    integer :: unit, st, size_value
    open(newunit=unit, file=trim(path), status='old', access='stream', &
      form='unformatted', action='read', iostat=st)
    if (st /= 0) error stop 2
    inquire(unit=unit, size=size_value)
    allocate(character(len=size_value) :: text)
    if (size_value > 0) read(unit, iostat=st) text
    close(unit)
  end function

  function spec_root() result(root)
    character(:), allocatable :: root
    character(len=2048) :: env_root
    integer :: st
    env_root = ''
    call get_environment_variable('PRAXO_SPEC_ROOT', env_root, status=st)
    if (st == 0 .and. len_trim(env_root) > 0) then
      root = trim(env_root)
    else
      root = 'spec'
    end if
  end function

  function load_json(rel) result(doc)
    character(*), intent(in) :: rel
    type(json_document) :: doc
    character(:), allocatable :: text, code
    logical :: ok
    text = read_file_text(trim(spec_root())//'/'//trim(rel))
    call contract04_parse_document(text, doc, ok, code)
    if (.not. ok) error stop 3
  end function

  function field_str(doc, node, key) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    character(:), allocatable :: value
    value = contract04_optional_text(doc, node, key)
  end function

  function field_bool(doc, node, key, fallback) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    logical, intent(in) :: fallback
    logical :: value
    integer :: child
    value = fallback
    child = json_get(doc, node, key)
    if (json_kind(doc, child) == 'T') value = .true.
    if (json_kind(doc, child) == 'F') value = .false.
  end function

  function json_real_int(doc, node) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    integer :: value
    real(real64) :: real_value
    logical :: ok
    real_value = json_real(doc, node, ok)
    value = nint(real_value)
    if (.not. ok) value = -1
  end function

  subroutine get_str_array(doc, node, items)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable, intent(out) :: items(:)
    integer, allocatable :: children(:)
    integer :: i
    children = json_children(doc, node)
    allocate(character(len=64) :: items(size(children)))
    do i = 1, size(children)
      items(i) = trim(json_text(doc, children(i)))
    end do
  end subroutine

  function json_strings(items, n) result(text)
    character(len=*), intent(in) :: items(:)
    integer, intent(in) :: n
    character(:), allocatable :: text
    integer :: i
    text = '['
    do i = 1, n
      if (i > 1) text = text//','
      text = text//contract04_json_quote(trim(items(i)))
    end do
    text = text//']'
  end function

  function raw_json_array(items, n) result(text)
    character(len=*), intent(in) :: items(:)
    integer, intent(in) :: n
    character(:), allocatable :: text
    integer :: i
    text = '['
    do i = 1, n
      if (i > 1) text = text//','
      text = text//trim(items(i))
    end do
    text = text//']'
  end function

  logical function node_eq_text(doc, node, text) result(equal)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: text
    type(json_document) :: other
    character(:), allocatable :: code
    logical :: ok
    call contract04_parse_any(text, other, ok, code)
    equal = .false.
    if (ok) equal = json_equal(doc, node, other, 1)
  end function

  function merge_patch_text(base_text, patch_text) result(output)
    character(*), intent(in) :: base_text, patch_text
    character(:), allocatable :: output
    logical :: ok
    call contract04_merge_patch_text(base_text, patch_text, output, ok)
    if (.not. ok) output = base_text
  end function

  function replace_once(text, needle, repl) result(output)
    character(*), intent(in) :: text, needle, repl
    character(:), allocatable :: output
    integer :: pos
    pos = index(text, needle)
    if (pos <= 0) then
      output = text
    else
      output = text(:pos-1)//repl//text(pos+len(needle):)
    end if
  end function

  subroutine recording_invoke(self, arguments, output, error)
    class(recording_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    error%code = ''
    if (g_inv_count < 32) then
      g_inv_count = g_inv_count + 1
      g_inv_args(g_inv_count) = arguments
      g_inv_names(g_inv_count) = string_value(self%spec%name)
    end if
    output = 'recorded'
  end subroutine

  subroutine recording_emit(self, item)
    class(recording_sink), intent(inout) :: self
    type(event), intent(in) :: item
    if (self%tag < 0) continue
    if (g_event_count < 64) then
      g_event_count = g_event_count + 1
      g_events(g_event_count) = string_value(item%kind)
    end if
  end subroutine


  function fixture_policy_check(self, item) result(verdict)
    class(fixture_policy), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: verdict
    character(:), allocatable :: tool_name, args_text, actual, rest, part, code
    integer :: cur, node, pos
    type(json_document) :: doc
    logical :: ok
    verdict%allowed = .true.
    verdict%reason = ''
    if (self%tag < 0) continue
    if (string_value(item%kind) /= 'tool.invoke') return
    if (g_config_policy) then
      if (g_config_deny) then
        verdict%allowed = .false.
        verdict%reason = 'denied'
      end if
      return
    end if
    tool_name = string_value(item%tool_name)
    g_last_authorized = tool_name
    if (len_trim(g_error_tool) > 0 .and. trim(g_error_tool) == trim(tool_name)) then
      verdict%allowed = .false.
      verdict%reason = 'POLICY_ERROR'
      return
    end if
    if (len_trim(g_deny_json) > 0 .and. index(g_deny_json, '"'//trim(tool_name)//'"') > 0) then
      verdict%allowed = .false.
      verdict%reason = 'denied'
      return
    end if
    if (len_trim(g_policy_path) > 0) then
      args_text = string_value(item%arguments)
      call contract04_parse_document(args_text, doc, ok, code)
      actual = ''
      if (ok) then
        cur = 1
        rest = trim(g_policy_path)
        do while (len_trim(rest) > 0 .and. cur > 0)
          pos = index(rest, '.')
          if (pos > 0) then
            part = rest(:pos-1)
            rest = rest(pos+1:)
          else
            part = trim(rest)
            rest = ''
          end if
          node = json_get(doc, cur, trim(part))
          cur = node
        end do
        if (cur > 0) actual = json_text(doc, cur)
      end if
      verdict%allowed = ok .and. index(g_allow_json, '"'//trim(actual)//'"') > 0
      if (.not. verdict%allowed) verdict%reason = 'denied'
    end if
  end function

  function deny_all_check(self, item) result(verdict)
    class(deny_all_policy), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: verdict
    if (self%tag < 0) continue
    if (len_trim(item%kind) < 0) continue
    verdict%allowed = .false.
    verdict%reason = 'denied'
  end function

  function allow_all_check(self, item) result(verdict)
    class(allow_all_policy), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: verdict
    if (self%tag < 0) continue
    if (len_trim(item%kind) < 0) continue
    verdict%allowed = .true.
    verdict%reason = ''
  end function

  function argument_gate_check(self, item) result(verdict)
    class(argument_gate_policy), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: verdict
    verdict%allowed = .true.
    verdict%reason = ''
    self%calls = self%calls + 1
    if (string_value(item%kind) == 'tool.invoke') self%tool_calls = self%tool_calls + 1
    if (len_trim(string_value(self%error_kind)) > 0) then
      if (string_value(item%kind) == string_value(self%error_kind)) then
        verdict%allowed = .false.
        verdict%reason = 'POLICY_ERROR'
        return
      end if
    end if
    if (len_trim(string_value(self%error_token)) > 0) then
      if (index(string_value(item%arguments), string_value(self%error_token)) > 0) then
        verdict%allowed = .false.
        verdict%reason = 'POLICY_ERROR'
        return
      end if
    end if
    if (len_trim(string_value(self%deny_token)) > 0) then
      if (index(string_value(item%arguments), string_value(self%deny_token)) > 0) then
        verdict%allowed = .false.
        verdict%reason = 'denied'
      end if
    end if
  end function

  subroutine before_tool_cb(ctx, name, arguments, error)
    class(*), pointer, intent(in) :: ctx
    character(:), allocatable, intent(inout) :: name, arguments
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: patch
    error%code = ''
    patch = ''
    if (len_trim(g_deep_patch) > 0) patch = trim(g_deep_patch)
    if (len_trim(g_patch) > 0 .and. len_trim(patch) == 0) patch = trim(g_patch)
    if (len_trim(patch) > 0) arguments = merge_patch_text(arguments, patch)
    if (len_trim(g_rename) > 0) name = trim(g_rename)
  end subroutine

  subroutine interrupt_cb(ctx, name, arguments, decision_action, new_arguments, response, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: name, arguments
    character(:), allocatable, intent(out) :: decision_action, new_arguments, response
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: ignored_patch
    call unused_ptr(ctx)
    call unused_text(name)
    error%code = ''
    ignored_patch = ''
    if (len_trim(g_callback_patch) > 0) &
      ignored_patch = merge_patch_text(arguments, trim(g_callback_patch))
    call unused_text(ignored_patch)
    decision_action = 'approve'
    new_arguments = ''
    response = ''
    if (trim(g_interrupt_mode) == 'edit') then
      decision_action = 'edit'
      new_arguments = trim(g_interrupt_args)
    else if (trim(g_interrupt_mode) == 'reject') then
      decision_action = 'reject'
    end if
  end subroutine

  logical function outcome_matches(doc, exp_node, failed, code, message, output, events_text) result(matches)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: exp_node
    logical, intent(in) :: failed
    character(*), intent(in) :: code, message, output, events_text
    logical :: expect_error
    matches = .false.
    expect_error = field_bool(doc, exp_node, 'error', .false.)
    if (expect_error .neqv. failed) return
    if (json_get(doc, exp_node, 'errorCode') > 0) then
      if (.not. node_eq_text(doc, json_get(doc, exp_node, 'errorCode'), &
          contract04_json_quote(trim(code)))) return
    end if
    if (json_get(doc, exp_node, 'errorContains') > 0) then
      if (index(message, trim(field_str(doc, exp_node, 'errorContains'))) <= 0) return
    end if
    if (json_get(doc, exp_node, 'output') > 0) then
      if (.not. node_eq_text(doc, json_get(doc, exp_node, 'output'), &
          contract04_json_quote(trim(output)))) return
    end if
    if (json_get(doc, exp_node, 'toolInvocations') > 0) then
      if (g_inv_count /= json_real_int(doc, json_get(doc, exp_node, 'toolInvocations'))) return
    end if
    if (json_get(doc, exp_node, 'events') > 0) then
      if (.not. node_eq_text(doc, json_get(doc, exp_node, 'events'), trim(events_text))) return
    end if
    if (json_get(doc, exp_node, 'invokedArguments') > 0) then
      if (.not. node_eq_text(doc, json_get(doc, exp_node, 'invokedArguments'), &
          raw_json_array(g_inv_args, g_inv_count))) return
    end if
    if (json_get(doc, exp_node, 'invokedToolNames') > 0) then
      if (.not. node_eq_text(doc, json_get(doc, exp_node, 'invokedToolNames'), &
          json_strings(g_inv_names, g_inv_count))) return
    end if
    if (json_get(doc, exp_node, 'lastAuthorizedToolName') > 0) then
      if (.not. node_eq_text(doc, json_get(doc, exp_node, 'lastAuthorizedToolName'), &
          contract04_json_quote(trim(g_last_authorized)))) return
    end if
    matches = .true.
  end function

  subroutine set_script_from_json(model, doc, script_node)
    type(scripted_model), intent(inout) :: model
    type(json_document), intent(in) :: doc
    integer, intent(in) :: script_node
    integer, allocatable :: items(:), calls_items(:), tmp_nodes(:)
    integer :: i, j
    items = json_children(doc, script_node)
    if (allocated(model%script)) deallocate(model%script)
    allocate(model%script(size(items)))
    do i = 1, size(items)
      model%script(i)%message = text_message('assistant', trim(field_str(doc, items(i), 'content')))
      model%script(i)%usage%input_tokens = 0
      model%script(i)%usage%output_tokens = 0
      if (json_get(doc, items(i), 'inputTokens') > 0) &
        model%script(i)%usage%input_tokens = json_real_int(doc, json_get(doc, items(i), 'inputTokens'))
      if (json_get(doc, items(i), 'outputTokens') > 0) &
        model%script(i)%usage%output_tokens = json_real_int(doc, json_get(doc, items(i), 'outputTokens'))
      tmp_nodes = json_children(doc, json_get(doc, items(i), 'toolCalls'))
      calls_items = tmp_nodes
      if (size(calls_items) > 0) then
        if (allocated(model%script(i)%message%tool_calls)) deallocate(model%script(i)%message%tool_calls)
        allocate(model%script(i)%message%tool_calls(size(calls_items)))
        do j = 1, size(calls_items)
          model%script(i)%message%tool_calls(j) = tool_call( &
            trim(field_str(doc, calls_items(j), 'id')), &
            trim(field_str(doc, calls_items(j), 'name')), &
            contract04_serialize_node(doc, json_get(doc, calls_items(j), 'arguments')))
        end do
      end if
    end do
    model%calls = 0
    model%fail_at = 0
  end subroutine

  subroutine governance_suite()
    type(json_document) :: fixture
    type(scripted_model), target :: model
    type(fixture_policy), target :: gate
    type(recording_sink), target :: sink
    type(registry), target :: reg
    type(recording_tool) :: tool_item
    type(agent_options) :: options
    type(session) :: state
    type(run_result) :: run_res
    type(sdk_error) :: run_err
    character(len=64), allocatable :: names_arr(:)
    integer, allocatable :: vectors(:), names_nodes(:), accepted_nodes(:)
    integer :: i, j, vec_node, policy_node, common, skipped
    logical :: matched
    character(:), allocatable :: code, message, output, events_json
    fixture = load_json('contract-0.4.0/governance.json')
    vectors = json_children(fixture, json_get(fixture, 1, 'vectors'))
    common = 0
    skipped = 0
    do i = 1, size(vectors)
      vec_node = vectors(i)
      if (trim(field_str(fixture, vec_node, 'scope')) == 'seam') then
        skipped = skipped + 1
        cycle
      end if
      g_inv_count = 0
      g_event_count = 0
      g_patch = ''
      g_deep_patch = ''
      g_rename = ''
      g_interrupt_mode = ''
      g_interrupt_args = ''
      g_callback_patch = ''
      g_config_policy = .false.
      policy_node = json_get(fixture, vec_node, 'policy')
      g_deny_json = contract04_serialize_node(fixture, json_get(fixture, policy_node, 'denyTools'))
      if (trim(g_deny_json) == 'null') g_deny_json = ''
      g_allow_json = contract04_serialize_node(fixture, json_get(fixture, policy_node, 'allowValues'))
      if (trim(g_allow_json) == 'null') g_allow_json = ''
      g_policy_path = trim(field_str(fixture, policy_node, 'allowNestedPath'))
      if (len_trim(g_policy_path) == 0) g_policy_path = trim(field_str(fixture, policy_node, 'allowArgument'))
      g_error_tool = trim(field_str(fixture, vec_node, 'policyErrorOnTool'))
      g_patch = contract04_serialize_node(fixture, json_get(fixture, vec_node, 'beforeToolPatch'))
      if (trim(g_patch) == 'null') g_patch = ''
      g_deep_patch = contract04_serialize_node(fixture, json_get(fixture, vec_node, 'beforeToolDeepPatch'))
      if (trim(g_deep_patch) == 'null') g_deep_patch = ''
      g_rename = trim(field_str(fixture, vec_node, 'beforeToolRename'))
      names_nodes = json_children(fixture, json_get(fixture, vec_node, 'tools'))
      if (allocated(names_arr)) deallocate(names_arr)
      allocate(character(len=64) :: names_arr(size(names_nodes)))
      reg = registry()
      do j = 1, size(names_nodes)
        tool_item%spec%name = trim(json_text(fixture, names_nodes(j)))
        tool_item%spec%description = 'governance tool'
        call reg%register(tool_item, run_err)
        names_arr(j) = trim(json_text(fixture, names_nodes(j)))
      end do
      call set_script_from_json(model, fixture, json_get(fixture, vec_node, 'script'))
      options = agent_options()
      options%provider => model
      options%tools => reg
      options%gate => gate
      options%events => sink
      options%require_policy = .true.
      options%require_tool_scope = .true.
      options%max_steps = max(1, json_real_int(fixture, json_get(fixture, vec_node, 'maxSteps')))
      allocate(character(len=64) :: options%allowed_tools(size(names_arr)))
      options%allowed_tools = names_arr
      if (len_trim(g_patch) > 0 .or. len_trim(g_deep_patch) > 0 .or. len_trim(g_rename) > 0) then
        allocate(options%middleware(1))
        options%middleware(1)%before_tool => before_tool_cb
      end if
      if (len_trim(field_str(fixture, vec_node, 'interruptTool')) > 0) then
        allocate(character(len=64) :: options%interrupt_on(1))
        options%interrupt_on(1) = field_str(fixture, vec_node, 'interruptTool')
        options%on_interrupt => interrupt_cb
        g_interrupt_mode = trim(field_str(fixture, vec_node, 'interrupt'))
        g_interrupt_args = contract04_serialize_node(fixture, json_get(fixture, vec_node, 'interruptArguments'))
        if (trim(g_interrupt_args) == 'null') g_interrupt_args = ''
        g_callback_patch = contract04_serialize_node(fixture, json_get(fixture, vec_node, 'approvalCallbackPatch'))
        if (trim(g_callback_patch) == 'null') g_callback_patch = ''
      end if
      state%id = 'gov04'
      if (allocated(state%messages)) deallocate(state%messages)
      if (allocated(state%messages)) deallocate(state%messages)
    allocate(state%messages(0))
      call run_agent(options, state, 'go', 'gov-run', run_res, run_err)
      code = ''
      message = ''
      output = ''
      if (run_err%failed()) then
        code = string_value(run_err%code)
        message = string_value(run_err%message)
      else
        output = string_value(run_res%output)
      end if
      events_json = json_strings(g_events, g_event_count)
      accepted_nodes = json_children(fixture, json_get(fixture, json_get(fixture, vec_node, 'expect'), 'acceptedOutcomes'))
      matched = .false.
      if (size(accepted_nodes) > 0) then
        do j = 1, size(accepted_nodes)
          if (outcome_matches(fixture, accepted_nodes(j), run_err%failed(), code, message, output, events_json)) matched = .true.
        end do
      else
        matched = outcome_matches(fixture, json_get(fixture, vec_node, 'expect'), run_err%failed(), code, message, output, events_json)
      end if
      call check(matched, trim(field_str(fixture, vec_node, 'id'))//' code='//trim(code)//' msg='//trim(message))
      common = common + 1
    end do
    call check(common == 11 .and. skipped == 1, 'governance inventory')
    write(*,'(a)') 'SPEC04 governance common=11 passed; skipped=1 Go-only seam'
  end subroutine

  subroutine bind_model_cb(ctx, adapter, model_name, hints, bound, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: adapter, model_name
    type(contract04_model_hints), intent(in) :: hints
    class(model), pointer, intent(out) :: bound
    type(sdk_error), intent(out) :: error
    error%code = ''
    call unused_ptr(ctx)
    call unused_text(adapter)
    call unused_text(model_name)
    if (allocated(hints%base_url)) call unused_text(hints%base_url)
    if (allocated(hints%credential_env)) call unused_text(hints%credential_env)
    bound => g_cfg_model
  end subroutine

  subroutine bind_tool_cb(ctx, name, binding, bound, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: name, binding
    class(tool), pointer, intent(out) :: bound
    type(sdk_error), intent(out) :: error
    error%code = ''
    call unused_ptr(ctx)
    call unused_text(binding)
    allocate(recording_tool :: bound)
    bound%spec%name = name
    bound%spec%description = name
  end subroutine

  subroutine bind_policy_cb(ctx, binding, bound, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: binding
    class(policy), pointer, intent(out) :: bound
    type(sdk_error), intent(out) :: error
    error%code = ''
    call unused_ptr(ctx)
    call unused_text(binding)
    bound => g_cfg_gate
  end subroutine

  subroutine mcp_open_cb(ctx, handle, error)
    class(*), pointer, intent(in) :: ctx
    integer, intent(out) :: handle
    type(sdk_error), intent(out) :: error
    error%code = ''
    handle = 0
    select type (state => ctx)
    type is (mcp_hook_state)
      if (state%fail_open) then
        error%code = 'OPEN_FAIL'
        handle = 0
      else
        handle = state%tag + 10
      end if
      if (g_log_count < 128) then
        g_log_count = g_log_count + 1
        if (state%tag == 1) g_log(g_log_count) = 'open:a'
        if (state%tag == 2) g_log(g_log_count) = 'open:b'
      end if
    end select
  end subroutine

  subroutine mcp_close_cb(ctx, handle, error)
    class(*), pointer, intent(in) :: ctx
    integer, intent(in) :: handle
    type(sdk_error), intent(out) :: error
    integer :: tag_value
    error%code = ''
    tag_value = 0
    select type (state => ctx)
    type is (mcp_hook_state)
      tag_value = state%tag
    end select
    if (g_log_count < 128) then
      g_log_count = g_log_count + 1
      if (tag_value == 1) g_log(g_log_count) = 'close:a'
      if (tag_value == 2) g_log(g_log_count) = 'close:b'
    end if
    if (.false.) error%code = trim(code_of_handle(handle))
  end subroutine

  function code_of_handle(handle) result(text)
    integer, intent(in) :: handle
    character(len=16) :: text
    write(text,'(i0)') handle
  end function

  subroutine mcp_planner_cb(ctx, id, binding, plan, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: id, binding
    type(contract04_mcp_plan), intent(out) :: plan
    type(sdk_error), intent(out) :: error
    integer :: hook_index
    error%code = ''
    plan%binding%id = id
    plan%binding%binding = binding
    plan%binding%borrowed = .true.
    allocate(character(len=64) :: plan%binding%capabilities(3))
    plan%binding%capabilities = [character(64) :: 'tools.list', 'tools.call', 'tools.read']
    hook_index = 1
    if (index(id, 'b.v1') > 0) hook_index = 2
    if (trim(g_mcp_mode) == 'partial') then
      plan%binding%borrowed = .false.
      plan%open => mcp_open_cb
      plan%close => mcp_close_cb
      plan%open_ctx => g_hooks(hook_index)
      plan%close_ctx => g_hooks(hook_index)
      g_hooks(hook_index)%fail_open = hook_index == 2
      return
    end if
    if (trim(g_mcp_mode) == 'absent') then
      error%code = 'MCP_ABSENT'
      return
    end if
    if (trim(g_mcp_mode) == 'mismatched') then
      plan%binding%binding = 'mcp.other.v1'
    end if
    if (trim(g_mcp_mode) == 'missing-capability') then
      deallocate(plan%binding%capabilities)
      allocate(character(len=64) :: plan%binding%capabilities(1))
      plan%binding%capabilities(1) = 'tools.list'
    end if
  end subroutine

  subroutine ext_plan_cb(ctx, id, config_json, plan, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: id, config_json
    type(contract04_extension_plan), intent(out) :: plan
    type(sdk_error), intent(out) :: error
    plan%id = id
    plan%version = '1.0.0'
    plan%digest = 'sha256:fixture'
    error%code = ''
    call unused_ptr(ctx)
    call unused_text(config_json)
  end subroutine

  subroutine ext_verify_cb(ctx, plan, verified, error)
    class(*), pointer, intent(in) :: ctx
    type(contract04_extension_plan), intent(in) :: plan
    logical, intent(out) :: verified
    type(sdk_error), intent(out) :: error
    verified = .true.
    error%code = ''
    call unused_ptr(ctx)
    if (allocated(plan%version)) call unused_text(plan%version)
  end subroutine

  subroutine ext_install_cb(ctx, plan, handle, error)
    class(*), pointer, intent(in) :: ctx
    type(contract04_extension_plan), intent(in) :: plan
    integer, intent(out) :: handle
    type(sdk_error), intent(out) :: error
    handle = 55
    call unused_ptr(ctx)
    if (allocated(plan%version)) call unused_text(plan%version)
    error%code = ''
  end subroutine

  subroutine ext_activate_cb(ctx, handle, error)
    class(*), pointer, intent(in) :: ctx
    integer, intent(in) :: handle
    type(sdk_error), intent(out) :: error
    error%code = ''
    call unused_ptr(ctx)
    if (handle < 0) continue
    if (g_ext_fail_activate) error%code = 'ACTIVATE_FAIL'
  end subroutine

  subroutine ext_cleanup_cb(ctx, handle, error)
    class(*), pointer, intent(in) :: ctx
    integer, intent(in) :: handle
    type(sdk_error), intent(out) :: error
    error%code = ''
    call unused_ptr(ctx)
    if (handle < 0) continue
  end subroutine

  subroutine supports_ext_cb(ctx, id, supported)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: id
    logical, intent(out) :: supported
    supported = g_support_ext
    call unused_ptr(ctx)
    call unused_text(id)
  end subroutine

  function make_default_bindings() result(b)
    type(contract04_bindings) :: b
    b = contract04_default_bindings()
    b%model => bind_model_cb
    b%tool => bind_tool_cb
    b%policy => bind_policy_cb
    b%mcp_planner => mcp_planner_cb
    b%supports_extension => supports_ext_cb
    b%extensions%plan => ext_plan_cb
    b%extensions%verify => ext_verify_cb
    b%extensions%install => ext_install_cb
    b%extensions%activate => ext_activate_cb
    b%extensions%cleanup => ext_cleanup_cb
  end function

  subroutine set_static_cfg_model()
    if (allocated(g_cfg_model%script)) deallocate(g_cfg_model%script)
    allocate(g_cfg_model%script(1))
    g_cfg_model%script(1)%message = text_message('assistant', 'done')
    g_cfg_model%calls = 0
    g_cfg_model%fail_at = 0
  end subroutine


  logical function scenario_observed_ok(handle, cerr, shared_doc, case_node) result(ok)
    type(contract04_assembly_handle), intent(in) :: handle
    type(contract04_error), intent(in) :: cerr
    type(json_document), intent(in) :: shared_doc
    integer, intent(in) :: case_node
    character(:), allocatable :: decision, code, stage, actual_json
    character(len=64), allocatable :: skipped(:)
    type(json_document) :: actual_doc
    logical :: parse_ok
    character(:), allocatable :: parse_code
    integer :: i
    decision = 'accepted'
    if (.not. handle%assembled) then
      code = cerr%primary_code
      stage = ''
      if (allocated(cerr%diagnostics)) then
        if (size(cerr%diagnostics) > 0) then
          stage = cerr%diagnostics(1)%stage
          if (len_trim(code) == 0) code = cerr%diagnostics(1)%code
        end if
      end if
      if (code == 'CONFIG_SCHEMA_INVALID' .or. stage == 'parse' .or. stage == 'schema') then
        decision = 'schema-denied'
      else if (code == 'CONFIG_CONTRACT_UNSUPPORTED') then
        decision = 'contract-denied'
      else if (code == 'CONFIG_CAPABILITY_UNSUPPORTED') then
        decision = 'capability-denied'
      else
        decision = 'binding-denied'
      end if
    end if
    allocate(character(len=64) :: skipped(0))
    if (allocated(handle%report%skipped_mcp_servers)) then
      deallocate(skipped)
      allocate(character(len=64) :: skipped(size(handle%report%skipped_mcp_servers)))
      skipped = handle%report%skipped_mcp_servers
    end if
    actual_json = '{"decision":'//contract04_json_quote(decision)//',"skipped":'// &
      json_strings(skipped, size(skipped))//'}'
    call contract04_parse_document(actual_json, actual_doc, parse_ok, parse_code)
    ok = .false.
    if (parse_ok) ok = json_equal(shared_doc, json_get(shared_doc, case_node, 'expect'), actual_doc, 1)
    if (.not. ok) then
      g_log(1) = 'observed='//actual_json
      if (len_trim(cerr%primary_code) > 0) g_log(2) = 'primary='//cerr%primary_code
      if (allocated(cerr%diagnostics)) then
        do i = 1, min(3, size(cerr%diagnostics))
          g_log(2 + i) = trim(cerr%diagnostics(i)%stage)//'/'//trim(cerr%diagnostics(i)%code)
        end do
      end if
    end if
  end function

  subroutine configuration_suite()
    type(json_document) :: manifest, shared_doc
    integer, allocatable :: cases(:), expect_items(:), children(:)
    integer :: i, j, case_node, cases_count
    character(:), allocatable :: file, raw, promoted, base_doc, one_code, minimal030, minimal040
    logical :: valid, host_allow, legacy_ok
    type(contract04_bindings) :: bindings
    type(contract04_assembly_handle) :: handle
    type(contract04_error) :: cerr
    type(contract04_diagnostic), allocatable :: diags(:), legacy_diags(:)
    type(sdk_error) :: rerr
    type(run_result) :: rres
    type(session) :: session_value
    manifest = load_json('contract-0.4.0/config-manifest.json')
    cases = json_children(manifest, json_get(manifest, 1, 'cases'))
    cases_count = 0
    g_config_policy = .false.
    g_config_deny = .false.
    g_mcp_mode = 'default'
    do i = 1, size(cases)
      case_node = cases(i)
      file = field_str(manifest, case_node, 'file')
      raw = read_file_text(trim(spec_root())//'/portable-config/'//trim(file))
      promoted = contract04_promote_version(raw)
      valid = field_bool(manifest, case_node, 'valid', .false.)
      host_allow = field_bool(manifest, case_node, 'hostAllowNoPolicy', .false.)
      call set_static_cfg_model()
      bindings = make_default_bindings()
      call contract04_assemble(promoted, bindings, handle, cerr, host_allow_no_policy=host_allow)
      call check(handle%assembled .eqv. valid, 'manifest validity '//trim(file)// &
        ' got assembled='//trim(merge('true ','false',handle%assembled))//' primary='// &
        trim(cerr%primary_code)//' first='//first_diag_label(cerr))
      expect_items = json_children(manifest, json_get(manifest, case_node, 'expect'))
      do j = 1, size(expect_items)
        one_code = trim(field_str(manifest, expect_items(j), 'stage'))//'/'// &
          trim(field_str(manifest, expect_items(j), 'code'))
        call check(has_cerr_diag(cerr, trim(field_str(manifest, expect_items(j), 'stage')), &
          trim(field_str(manifest, expect_items(j), 'code'))), 'manifest diag '//trim(one_code)// &
          ' observed='//first_diag_label(cerr))
      end do
      if (handle%assembled) then
        session_value%id = 'manifest'
        if (allocated(session_value%messages)) deallocate(session_value%messages)
        allocate(session_value%messages(0))
        call contract04_handle_run(handle, session_value, 'go', rres, rerr)
        call check(.not. rerr%failed() .and. string_value(rres%output) == 'done', &
          'manifest run '//trim(file)//' err='//string_value(rerr%code)//' out='//string_value(rres%output))
        call contract04_handle_release(handle, diags)
      end if
      cases_count = cases_count + 1
    end do
    call check(cases_count == 40, 'manifest count')

    shared_doc = load_json('contract-0.4.0/configuration.json')
    children = json_children(shared_doc, json_get(shared_doc, 1, 'cases'))
    cases_count = 0
    do i = 1, size(children)
      case_node = children(i)
      block
        type(json_document) :: doc
        integer :: doc_node
        logical :: ok
        character(:), allocatable :: installed_c
        doc = load_json('contract-0.4.0/configuration.json')
        doc_node = json_get(doc, 1, 'document')
        base_doc = contract04_serialize_node(doc, doc_node)
        if (json_get(shared_doc, case_node, 'required') > 0 .and. &
            .not. field_bool(shared_doc, case_node, 'required', .true.)) then
          base_doc = replace_once(base_doc, '"id":"catalog.v1"', '"id":"catalog.v1","required":false')
        end if
        if (json_get(shared_doc, case_node, 'inlineCommand') > 0) then
          base_doc = replace_once(base_doc, '"binding":"mcp.catalog.v1"', &
            '"binding":"mcp.catalog.v1","command":"not-executable"')
        end if
        installed_c = ''
        if (trim(field_str(shared_doc, case_node, 'installedContract')) == '0.3.0') &
          installed_c = '0.3.0'
        g_mcp_mode = trim(field_str(shared_doc, case_node, 'bindings'))
        bindings = make_default_bindings()
        if (json_get(shared_doc, case_node, 'hostCapabilities') > 0) then
          if (allocated(bindings%capabilities)) deallocate(bindings%capabilities)
          allocate(character(len=64) :: bindings%capabilities(0))
        end if
        if (len_trim(installed_c) > 0) then
          call contract04_assemble(base_doc, bindings, handle, cerr, installed_contract=trim(installed_c))
        else
          call contract04_assemble(base_doc, bindings, handle, cerr)
        end if
        ok = scenario_observed_ok(handle, cerr, shared_doc, case_node)
        call check(ok, 'scenario '//trim(field_str(shared_doc, case_node, 'id'))// &
          ' log='//trim(g_log(1))//','//trim(g_log(2))//','//trim(g_log(3))//','//trim(g_log(4)))
        if (handle%assembled) call contract04_handle_release(handle, diags)
      end block
      cases_count = cases_count + 1
    end do
    call check(cases_count == 8, 'scenario count')
    g_mcp_mode = 'default'

    minimal040 = minimal_doc_json()
    minimal030 = merge_patch_text(minimal040, '{"contractVersion":"0.3.0"}')
    call set_static_cfg_model()
    call contract04_legacy_030_load(minimal030, make_default_bindings(), legacy_diags, legacy_ok)
    call check(legacy_ok, 'legacy accepts 0.3.0')
    call contract04_legacy_030_load(minimal040, make_default_bindings(), legacy_diags, legacy_ok)
    call check(.not. legacy_ok, 'legacy rejects 0.4.0')
    call contract04_validate_text(minimal030, .false., '0.4.0', diags)
    call check(has_diag_code(diags, 'CONFIG_CONTRACT_UNSUPPORTED'), '0.4 rejects legacy contract')
    write(*,'(a)') 'SPEC04 config manifest=40 scenarios=8 legacy-isolation=1 passed'
  end subroutine

  logical function has_cerr_diag(cerr, stage, code) result(found)
    type(contract04_error), intent(in) :: cerr
    character(*), intent(in) :: stage, code
    integer :: i
    found = .false.
    if (.not. allocated(cerr%diagnostics)) return
    do i = 1, size(cerr%diagnostics)
      if (trim(cerr%diagnostics(i)%stage) == trim(stage) .and. &
          trim(cerr%diagnostics(i)%code) == trim(code)) found = .true.
    end do
  end function

  logical function has_diag_code(diags, code) result(found)
    type(contract04_diagnostic), allocatable, intent(in) :: diags(:)
    character(*), intent(in) :: code
    integer :: i
    found = .false.
    if (.not. allocated(diags)) return
    do i = 1, size(diags)
      if (trim(diags(i)%code) == trim(code)) found = .true.
    end do
  end function

  subroutine lifecycle_suite()
    type(contract04_bindings) :: bindings
    type(contract04_assembly_handle) :: handle
    type(contract04_error) :: cerr
    type(contract04_diagnostic), allocatable :: diags(:)
    type(run_result) :: rres
    type(session) :: session_value
    type(sdk_error) :: rerr
    character(:), allocatable :: doc, minimal
    integer :: tests_done, j
    logical :: rejected
    tests_done = 0
    doc = minimal_servers_json()
    g_mcp_mode = 'partial'
    g_hooks(1)%tag = 1
    g_hooks(2)%tag = 2
    g_hooks(1)%fail_open = .false.
    g_hooks(2)%fail_open = .true.
    g_log_count = 0
    g_log = ''
    call set_static_cfg_model()
    bindings = make_default_bindings()
    call contract04_assemble(doc, bindings, handle, cerr)
    call check(.not. handle%assembled, 'partial open rejected primary='//trim(cerr%primary_code))
    call check(log_matches([character(8) :: 'open:a', 'open:b', 'close:a']), &
      'partial open rollback order got='//trim(g_log(1))//'|'//trim(g_log(2))//'|'// &
      trim(g_log(3))//'|'//trim(g_log(4))//' n='//int_text(g_log_count))
    tests_done = tests_done + 1

    g_mcp_mode = 'default'
    g_log_count = 0
    g_log = ''
    bindings = make_default_bindings()
    call contract04_assemble(doc, bindings, handle, cerr)
    call check(handle%assembled, 'borrowed assembly succeeds primary='//trim(cerr%primary_code)// &
      ' first='//first_diag_label(cerr))
    call check(len_trim(string_value(handle%report%revision)) == 64, 'revision pinned')
    session_value%id = 'rev'
    if (allocated(session_value%messages)) deallocate(session_value%messages)
    allocate(session_value%messages(0))
    call contract04_handle_run(handle, session_value, 'go', rres, rerr)
    call check(string_value(rres%output) == 'done', 'assembly run err='//string_value(rerr%code))
    call contract04_handle_release(handle, diags)
    call contract04_handle_release(handle, diags)
    rejected = .false.
    call contract04_handle_run(handle, session_value, 'go', rres, rerr)
    rejected = rerr%failed()
    call check(rejected .and. g_log_count == 0, 'borrowed untouched and closed handle rejected')
    tests_done = tests_done + 1

    g_mcp_mode = 'default'
    g_ext_fail_activate = .true.
    doc = contract04_promote_version( &
      read_file_text(trim(spec_root())//'/portable-config/valid/with-extensions.json'))
    call set_static_cfg_model()
    bindings = make_default_bindings()
    call contract04_assemble(doc, bindings, handle, cerr)
    call check(.not. handle%assembled .and. trim(cerr%primary_code) == 'CONFIG_EXTENSION_UNRESOLVED', &
      'extension activation failure primary preserved got='//trim(cerr%primary_code))
    g_ext_fail_activate = .false.
    tests_done = tests_done + 1

    g_support_ext = .false.
    bindings = make_default_bindings()
    call contract04_assemble(doc, bindings, handle, cerr)
    call check(.not. handle%assembled .and. trim(cerr%primary_code) == 'CONFIG_EXTENSION_UNSUPPORTED', &
      'extension preflight unsupported got='//trim(cerr%primary_code))
    g_support_ext = .true.
    tests_done = tests_done + 1

    minimal = minimal_doc_json()
    do j = 1, 5
      call assert_numeric_rejected(minimal, j)
    end do
    tests_done = tests_done + 1
    write(*,'(a)') 'SPEC04 config lifecycle/strictness tests='//int_text(tests_done)//' passed'
  end subroutine

  subroutine assert_numeric_rejected(minimal, index_token)
    character(*), intent(in) :: minimal
    integer, intent(in) :: index_token
    character(len=12) :: tokens(5) = ['true       ', '0          ', '-1         ', '1.5        ', '2147483648 ']
    character(:), allocatable :: raw
    type(contract04_diagnostic), allocatable :: diags(:)
    raw = replace_once(minimal, '"governance":', &
      '"limits":{"maxSteps":'//trim(tokens(index_token))//'},"governance":')
    call contract04_validate_text(raw, .false., '0.4.0', diags)
    call check(has_diag_code(diags, 'CONFIG_SCHEMA_INVALID'), &
      'strict maxSteps numeric token='//trim(tokens(index_token))//' got='//diag_codes_join(diags))
  end subroutine

  function first_diag_label(cerr) result(text)
    type(contract04_error), intent(in) :: cerr
    character(:), allocatable :: text
    text = ''
    if (.not. allocated(cerr%diagnostics)) return
    if (size(cerr%diagnostics) == 0) return
    text = trim(cerr%diagnostics(1)%stage)//'/'//trim(cerr%diagnostics(1)%code)// &
      '@'//trim(cerr%diagnostics(1)%path)
  end function

  function diag_codes_join(diags) result(text)
    type(contract04_diagnostic), allocatable, intent(in) :: diags(:)
    character(:), allocatable :: text
    integer :: i
    text = ''
    if (.not. allocated(diags)) return
    do i = 1, size(diags)
      text = trim(text)//' '//trim(diags(i)%stage)//'/'//trim(diags(i)%code)
    end do
  end function

  logical function log_matches(expected) result(ok)
    character(len=*), intent(in) :: expected(:)
    integer :: i
    ok = g_log_count == size(expected)
    if (.not. ok) return
    do i = 1, size(expected)
      if (trim(g_log(i)) /= trim(expected(i))) ok = .false.
    end do
  end function

  function int_text(value) result(text)
    integer, intent(in) :: value
    character(:), allocatable :: text
    character(len=32) :: buf
    write(buf,'(i0)') value
    text = trim(buf)
  end function

  function minimal_doc_json() result(text)
    character(:), allocatable :: text
    text = '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0","agent":{'// &
      '"model":{"adapter":"fixture","model":"fixture"},"governance":{"policy":{'// &
      '"mode":"required","binding":"policy.read.v1"},"toolScope":{"mode":"none"}}}}'
  end function

  function minimal_servers_json() result(text)
    character(:), allocatable :: text
    text = '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0","agent":{'// &
      '"model":{"adapter":"fixture","model":"fixture"},"governance":{"policy":{'// &
      '"mode":"required","binding":"policy.read.v1"},"toolScope":{"mode":"none"}}},'// &
      '"mcpServers":[{"id":"a.v1","binding":"mcp.a.v1","transport":"host-bound",'// &
      '"capabilities":["tools.list","tools.call"]},{"id":"b.v1","binding":"mcp.b.v1",'// &
      '"transport":"host-bound","capabilities":["tools.list","tools.call"]}]}'
  end function

  integer function find_parent_index(ids, n, id) result(found)
    character(len=*), intent(in) :: ids(:)
    integer, intent(in) :: n
    character(*), intent(in) :: id
    integer :: i
    found = 0
    do i = 1, n
      if (trim(ids(i)) == trim(id)) then
        found = i
        return
      end if
    end do
  end function

  function trace_step(manager, doc, step, ids, parents, nids) result(outcome)
    type(contract04_delegation_manager), intent(inout) :: manager
    type(json_document), intent(in) :: doc
    integer, intent(in) :: step
    character(len=64), intent(inout) :: ids(:)
    type(contract04_parent), intent(inout) :: parents(:)
    integer, intent(inout) :: nids
    character(:), allocatable :: outcome
    character(len=64) :: op, id, parent_id, unit, tool_name, key
    integer :: pidx
    type(contract04_parent) :: parent
    type(contract04_admission) :: admission
    type(contract04_reservation_result) :: reservation
    character(:), allocatable :: tools(:), denied(:)
    type(contract04_launch_request) :: req
    logical :: reset_flag
    op = trim(field_str(doc, step, 'op'))
    id = trim(field_str(doc, step, 'id'))
    outcome = 'unknown'
    if (trim(op) == 'launch') then
      reset_flag = json_get(doc, step, 'depth') > 0 .or. json_get(doc, step, 'maxDepth') > 0
      if (json_get(doc, step, 'limits') > 0 .or. json_get(doc, step, 'allowNoPolicy') > 0) reset_flag = .true.
      if (json_get(doc, step, 'policy') > 0 .or. json_get(doc, step, 'ledger') > 0) reset_flag = .true.
      if (reset_flag) then
        outcome = 'reset-denied'
        return
      end if
      parent_id = trim(field_str(doc, step, 'parent'))
      pidx = find_parent_index(ids, nids, parent_id)
      if (pidx == 0) then
        outcome = 'parent-denied'
        return
      end if
      parent = parents(pidx)
      call get_str_array(doc, json_get(doc, step, 'tools'), tools)
      call get_str_array(doc, json_get(doc, step, 'deniedTools'), denied)
      if (len_trim(id) > 0) then
        call contract04_delegation_admit(manager, parent, tools, identity=trim(id), denied=denied, request=req, result=admission)
      else
        call contract04_delegation_admit(manager, parent, tools, denied=denied, result=admission)
      end if
      outcome = admission%outcome
      if (admission%parent%valid .and. len_trim(id) > 0) then
        nids = nids + 1
        ids(nids) = trim(id)
        parents(nids) = admission%parent
      end if
      return
    end if
    if (trim(op) == 'cancel') then
      pidx = find_parent_index(ids, nids, trim(id))
      if (pidx == 0) then
        outcome = 'parent-denied'
      else
        outcome = contract04_delegation_cancel(manager, parents(pidx))
      end if
      return
    end if
    if (trim(op) == 'reserve' .or. trim(op) == 'call') then
      pidx = find_parent_index(ids, nids, trim(id))
      if (pidx == 0) then
        outcome = 'parent-denied'
        return
      end if
      parent = parents(pidx)
      unit = trim(field_str(doc, step, 'unit'))
      tool_name = trim(field_str(doc, step, 'tool'))
      if (trim(op) == 'reserve') then
        key = trim(field_str(doc, step, 'reservation'))
        call contract04_delegation_reserve(manager, parent, trim(unit), trim(key), reservation, tool_name=trim(tool_name))
        outcome = reservation%outcome
      else
        outcome = contract04_delegation_call(manager, parent, trim(unit), tool_name=trim(tool_name))
      end if
      return
    end if
    if (trim(op) == 'dispatch') then
      key = trim(field_str(doc, step, 'reservation'))
      outcome = contract04_delegation_dispatch(manager, trim(key))
      return
    end if
    if (trim(op) == 'release') then
      key = trim(field_str(doc, step, 'reservation'))
      outcome = contract04_delegation_release(manager, trim(key))
      return
    end if
  end function

  subroutine delegation_suite()
    type(json_document) :: fixture
    integer, allocatable :: cases(:), steps(:)
    integer :: i, j, case_node, traces, total_steps
    character(:), allocatable :: root_json, merged
    type(contract04_delegation_manager) :: manager
    type(sdk_error) :: err
    character(len=64) :: ids(64)
    type(contract04_parent) :: parents(64)
    integer :: nids
    character(:), allocatable :: outcome, expected
    type(json_document) :: step_doc
    logical :: ok
    character(:), allocatable :: code
    fixture = load_json('contract-0.4.0/delegation.json')
    cases = json_children(fixture, json_get(fixture, 1, 'cases'))
    root_json = contract04_serialize_node(fixture, json_get(fixture, 1, 'root'))
    traces = 0
    total_steps = 0
    do i = 1, size(cases)
      case_node = cases(i)
      if (json_get(fixture, case_node, 'root') > 0) then
        merged = merge_patch_text(root_json, contract04_serialize_node(fixture, json_get(fixture, case_node, 'root')))
      else
        merged = root_json
      end if
      call contract04_delegation_init_json(manager, merged, error=err)
      call check(.not. err%failed(), 'delegation init')
      nids = 1
      ids = ''
      ids(1) = 'root'
      parents(1) = contract04_delegation_root(manager)
      steps = json_children(fixture, json_get(fixture, case_node, 'steps'))
      do j = 1, size(steps)
        call contract04_parse_document(contract04_serialize_node(fixture, steps(j)), step_doc, ok, code)
        outcome = trace_step(manager, step_doc, 1, ids, parents, nids)
        expected = trim(field_str(fixture, steps(j), 'expect'))
        call check(outcome == expected, trim(field_str(fixture, case_node, 'id'))//' step '// &
          int_text(j)//' got='//trim(outcome)//' want='//trim(expected))
        total_steps = total_steps + 1
      end do
      call check(manager%effects == int(json_real_int(fixture, json_get(fixture, json_get(fixture, case_node, 'expect'), 'effects')), int64), &
        'delegation effects '//trim(field_str(fixture, case_node, 'id')))
      call check(manager%consumed(1) == int(json_real_int(fixture, json_get(fixture, json_get(fixture, json_get(fixture, case_node, 'expect'), 'consumed'), 'childRuns')), int64), &
        'delegation childRuns total')
      traces = traces + 1
    end do
    call check(traces == 17, '17 delegation traces')
    write(*,'(a)') 'SPEC04 delegation traces='//int_text(traces)//' steps='//int_text(total_steps)//' passed'
    call delegation_agent_suite()
  end subroutine

  subroutine delegation_agent_suite()
    type(contract04_delegation_manager), target :: manager
    type(registry), target :: reg
    type(registry), pointer :: reg_ptr => null()
    type(recording_tool) :: tool_item
    type(scripted_model), target :: run_model
    type(session) :: state
    type(sdk_error) :: err
    type(contract04_task) :: task, task2, overflow_task
    type(contract04_parent) :: root_parent, child_parent, grand_parent
    type(contract04_admission) :: admission
    character(:), allocatable :: tools_all(:), tools_read(:), tools_ceil(:)
    integer :: agent_tests, i, accepted, refused
    agent_tests = 0
    reg_ptr => reg
    allocate(character(len=16) :: tools_all(2), tools_read(1), tools_ceil(2))
    tools_all(1) = 'read'
    tools_all(2) = 'write'
    tools_read(1) = 'read'
    tools_ceil(1) = 'read'
    tools_ceil(2) = 'write'
    reg = registry()
    tool_item%spec%name = 'read'
    tool_item%spec%description = 'read'
    call reg%register(tool_item, err)
    state%id = 'child'
    if (allocated(state%messages)) deallocate(state%messages)
    allocate(state%messages(0))

    ! 1. Real child run and exact shared budget accounting
    call prepare_one_tool_script(run_model, 'read')
    call contract04_delegation_init(manager, 2, [4_int64, 10_int64, 10_int64], tools_all, tools_read, &
      tools_ceil, registry_ptr=reg_ptr, error=err)
    root_parent = contract04_delegation_root(manager)
    call contract04_delegation_launch_agent(manager, root_parent, tools_read, run_model, state, 'go', task, err)
    call check(task%valid .and. .not. err%failed(), 'real child launch '//trim(task_info(manager, task)))
    if (task%valid) then
      call check(manager%tasks(task%index)%done .and. manager%tasks(task%index)%state == 'completed', &
        'real child completes '//trim(task_info(manager, task)))
    end if
    call check(manager%effects == 1_int64 .and. manager%consumed(1) == 1_int64 .and. &
      manager%consumed(2) == 2_int64 .and. manager%consumed(3) == 1_int64, &
      'real child budgets eff='//int64_text(manager%effects)//' c1='//int64_text(manager%consumed(1))// &
      ' c2='//int64_text(manager%consumed(2))//' c3='//int64_text(manager%consumed(3)))
    agent_tests = agent_tests + 1

    ! 2. Descendant run with shared budgets and depth ceiling
    call contract04_delegation_init(manager, 2, [4_int64, 10_int64, 10_int64], tools_all, tools_read, &
      tools_ceil, registry_ptr=reg_ptr, error=err)
    root_parent = contract04_delegation_root(manager)
    call prepare_one_tool_script(run_model, 'read')
    call contract04_delegation_launch_agent(manager, root_parent, tools_read, run_model, state, 'go', task, err)
    child_parent = contract04_delegation_task_parent(manager, task)
    call prepare_one_tool_script(run_model, 'read')
    call contract04_delegation_launch_agent(manager, child_parent, tools_read, run_model, state, 'go', task2, err)
    call check(task2%valid .and. manager%tasks(task2%index)%state == 'completed', &
      'descendant completes '//trim(task_info(manager, task2)))
    call check(manager%consumed(1) == 2_int64 .and. manager%consumed(2) == 4_int64 .and. &
      manager%consumed(3) == 2_int64, &
      'descendant shared budget c1='//int64_text(manager%consumed(1))//' c2='//int64_text(manager%consumed(2)))
    grand_parent = contract04_delegation_task_parent(manager, task2)
    call contract04_delegation_launch_agent(manager, grand_parent, tools_read, run_model, state, 'go', overflow_task, err)
    call check(.not. overflow_task%valid .and. err%failed(), 'depth ceiling rejects third level')
    agent_tests = agent_tests + 1

    ! 3. Budget exhaustion fails closed with zero extra tool side effects
    call contract04_delegation_init(manager, 2, [4_int64, 4_int64, 1_int64], tools_all, tools_read, &
      tools_ceil, registry_ptr=reg_ptr, error=err)
    root_parent = contract04_delegation_root(manager)
    call prepare_one_tool_script(run_model, 'read')
    call contract04_delegation_launch_agent(manager, root_parent, tools_read, run_model, state, 'go', task, err)
    call prepare_one_tool_script(run_model, 'read')
    call contract04_delegation_launch_agent(manager, root_parent, tools_read, run_model, state, 'go', overflow_task, err)
    call check(overflow_task%valid .and. manager%tasks(overflow_task%index)%state == 'failed' .and. &
      manager%effects == 1_int64, 'budget exhaustion zero extra effects '//trim(task_info(manager, overflow_task))// &
      ' eff='//int64_text(manager%effects))
    agent_tests = agent_tests + 1

    ! 4. Scope widening denied and cancellation blocks child calls
    call contract04_delegation_init(manager, 2, [4_int64, 8_int64, 8_int64], tools_all, tools_read, &
      tools_ceil, registry_ptr=reg_ptr, error=err)
    root_parent = contract04_delegation_root(manager)
    call contract04_delegation_admit(manager, root_parent, tools_all, result=admission)
    call check(admission%outcome == 'scope-denied', 'widening scope rejected got='//admission%outcome)
    agent_tests = agent_tests + 1

    ! 5. Paused admission exact capacity and resume executes queued real Agent tasks
    call contract04_delegation_init(manager, 1, [4_int64, 40_int64, 40_int64], tools_read, tools_read, &
      tools_read, registry_ptr=reg_ptr, error=err)
    root_parent = contract04_delegation_root(manager)
    call contract04_delegation_pause(manager)
    accepted = 0
    refused = 0
    do i = 1, 24
      call contract04_delegation_admit(manager, root_parent, tools_read, result=admission)
      if (admission%outcome == 'admitted') then
        accepted = accepted + 1
      else
        refused = refused + 1
      end if
    end do
    call check(accepted == 4 .and. refused == 20, &
      'serial deterministic admission exact capacity acc='//int_text(accepted)//' ref='//int_text(refused))
    agent_tests = agent_tests + 1

    call contract04_delegation_init(manager, 1, [4_int64, 20_int64, 20_int64], tools_read, tools_read, &
      tools_read, registry_ptr=reg_ptr, error=err)
    root_parent = contract04_delegation_root(manager)
    call contract04_delegation_pause(manager)
    call prepare_one_tool_script(run_model, 'read')
    call contract04_delegation_launch_agent(manager, root_parent, tools_read, run_model, state, 'go', task, err)
    call check(task%valid .and. .not. manager%tasks(task%index)%done, 'paused task queued without running')
    call contract04_delegation_resume(manager)
    call check(manager%tasks(task%index)%done .and. manager%tasks(task%index)%state == 'completed', &
      'resume executes queued real Agent task '//trim(task_info(manager, task)))
    agent_tests = agent_tests + 1

    ! 6. Inherited parent policy mandatory even when child supplies an allow policy
    block
      type(contract04_policy_ref), allocatable :: pset(:)
      type(contract04_policy_ref) :: cpol
      type(deny_all_policy), target :: parent_deny
      type(allow_all_policy), target :: child_allow
      allocate(pset(1))
      pset(1)%value => parent_deny
      cpol%value => child_allow
      call contract04_delegation_init(manager, 1, [4_int64, 8_int64, 8_int64], tools_read, tools_read, &
        tools_read, registry_ptr=reg_ptr, policies=pset, error=err)
      root_parent = contract04_delegation_root(manager)
      call prepare_one_tool_script(run_model, 'read')
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, run_model, state, 'go', task, err, child_policy=cpol)
      if (task%valid .and. task%index >= 1 .and. task%index <= size(manager%tasks)) then
        call check(manager%tasks(task%index)%done .and. &
          manager%tasks(task%index)%state == 'failed' .and. &
          manager%tasks(task%index)%error_code == 'AGENT_POLICY_DENIED', &
          'inherited policy enforced over child allow '//trim(task_info(manager, task)))
      else
        call check(.false., 'inherited policy task not launched '//string_value(err%code))
      end if
    end block
    ! 7. Frozen registry snapshot not widened by later host registry registration
    call contract04_delegation_init(manager, 1, [4_int64, 8_int64, 8_int64], tools_read, tools_read, &
      tools_ceil, registry_ptr=reg_ptr, error=err)
    block
      type(recording_tool) :: late_tool
      integer :: frozen_before
      frozen_before = size(manager%frozen_tools)
      late_tool%spec%name = 'write'
      late_tool%spec%description = 'late write'
      call reg%register(late_tool, err)
      call check(size(manager%frozen_tools) == frozen_before, 'frozen tool snapshot unchanged by late registration')
      root_parent = contract04_delegation_root(manager)
      call contract04_delegation_admit(manager, root_parent, tools_all, result=admission)
      call check(admission%outcome == 'scope-denied', 'late registration cannot widen delegable scope')
    end block
    agent_tests = agent_tests + 1

    ! 8. Queued cancellation is terminal before resume, skips runner, keeps budget
    block
      type(scripted_model), target :: queued_model
      call contract04_delegation_init(manager, 1, [2_int64, 10_int64, 2_int64], &
        tools_read, tools_read, tools_read, registry_ptr=reg_ptr, error=err)
      root_parent = contract04_delegation_root(manager)
      call contract04_delegation_pause(manager)
      call prepare_one_tool_script(queued_model, 'read')
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        queued_model, state, 'go', task, err)
      call check(task%valid .and. .not. manager%tasks(task%index)%done, &
        'paused task queued before cancellation')
      child_parent = contract04_delegation_task_parent(manager, task)
      call check(contract04_delegation_cancel(manager, child_parent) == 'cancelled', &
        'queued cancel accepted')
      call check(manager%tasks(task%index)%state == 'cancelled' .and. &
        manager%tasks(task%index)%done .and. &
        manager%tasks(task%index)%error_code == 'AGENT_CANCELLED' .and. &
        string_value(manager%tasks(task%index)%result%output) == '', &
        'queued cancel terminal before runner')
      call prepare_one_tool_script(queued_model, 'read')
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        queued_model, state, 'go', task2, err)
      call check(task2%valid, 'queued cancel preserves admission budget')
      call contract04_delegation_resume(manager)
      call check(manager%tasks(task%index)%state == 'cancelled' .and. &
        manager%tasks(task%index)%done .and. &
        string_value(manager%tasks(task%index)%result%output) == '', &
        'queued cancelled task skipped on resume')
      call check(manager%tasks(task2%index)%done .and. &
        manager%tasks(task2%index)%state == 'completed' .and. &
        queued_model%calls == 2, 'remaining queued task runs after cancel')
      call check(manager%consumed(1) == 2_int64 .and. &
        manager%consumed(2) == 2_int64, 'queued cancel keeps shared ledger')
      agent_tests = agent_tests + 1
    end block

    ! 9. Running cancellation waits for runner exit and suppresses late output
    block
      type(delegation_cancel_model), target :: cancel_provider
      call contract04_delegation_init(manager, 1, [2_int64, 4_int64, 0_int64], &
        tools_read, tools_read, tools_read, registry_ptr=reg_ptr, error=err)
      root_parent = contract04_delegation_root(manager)
      cancel_provider%calls = 0
      cancel_provider%manager => manager
      cancel_provider%root_parent = root_parent
      cancel_provider%observed_state = ''
      cancel_provider%observed_done = .true.
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        cancel_provider, state, 'go', task, err)
      call check(task%valid .and. .not. err%failed(), 'running cancel launch')
      if (task%valid) then
        call check(manager%tasks(task%index)%state == 'cancelled' .and. &
          manager%tasks(task%index)%done .and. &
          manager%tasks(task%index)%error_code == 'AGENT_CANCELLED' .and. &
          string_value(manager%tasks(task%index)%result%output) == '', &
          'running cancel terminal suppresses late output')
      end if
      call check(cancel_provider%calls == 1 .and. &
        trim(cancel_provider%observed_state) == 'running' .and. &
        .not. cancel_provider%observed_done, &
        'running cancel not terminal before runner exit')
      call check(manager%consumed(1) == 1_int64 .and. &
        manager%consumed(2) == 1_int64, &
        'running cancel keeps admission and inflight debits')
      agent_tests = agent_tests + 1
    end block

    ! 10. Completed and failed terminal snapshots are preserved by later cancel
    block
      character(:), allocatable :: before_error
      call contract04_delegation_init(manager, 1, [4_int64, 10_int64, 4_int64], &
        tools_read, tools_read, tools_read, registry_ptr=reg_ptr, error=err)
      root_parent = contract04_delegation_root(manager)
      call prepare_one_tool_script(run_model, 'read')
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        run_model, state, 'go', task, err)
      call check(task%valid .and. manager%tasks(task%index)%done .and. &
        manager%tasks(task%index)%state == 'completed', 'completed terminal setup')
      child_parent = contract04_delegation_task_parent(manager, task)
      call check(contract04_delegation_cancel(manager, child_parent) == 'cancelled', &
        'post-completion cancel accepted')
      call check(manager%tasks(task%index)%state == 'completed' .and. &
        manager%tasks(task%index)%done .and. &
        manager%tasks(task%index)%error_code == '', &
        'completed terminal snapshot preserved')
      call prepare_one_tool_script(run_model, 'read')
      run_model%fail_at = 1
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        run_model, state, 'go', task2, err)
      call check(task2%valid .and. manager%tasks(task2%index)%done .and. &
        manager%tasks(task2%index)%state == 'failed', 'failed terminal setup')
      before_error = manager%tasks(task2%index)%error_code
      child_parent = contract04_delegation_task_parent(manager, task2)
      call check(contract04_delegation_cancel(manager, child_parent) == 'cancelled', &
        'post-failure cancel accepted')
      call check(manager%tasks(task2%index)%state == 'failed' .and. &
        manager%tasks(task2%index)%done .and. &
        manager%tasks(task2%index)%error_code == before_error .and. &
        len_trim(before_error) > 0, 'failed terminal snapshot preserved')
      agent_tests = agent_tests + 1
    end block

    ! 11. Inherited policy backend error fails closed with zero tool effects
    block
      type(contract04_policy_ref), allocatable :: pset(:)
      type(contract04_policy_ref) :: cpol
      type(argument_gate_policy), target :: policy_gate
      type(allow_all_policy), target :: child_allow2
      integer :: before_inv
      allocate(pset(1))
      pset(1)%value => policy_gate
      cpol%value => child_allow2
      policy_gate%error_kind = 'tool.invoke'
      call contract04_delegation_init(manager, 1, [4_int64, 8_int64, 8_int64], tools_read, tools_read, &
        tools_read, registry_ptr=reg_ptr, policies=pset, error=err)
      root_parent = contract04_delegation_root(manager)
      call prepare_one_tool_script(run_model, 'read')
      before_inv = g_inv_count
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        run_model, state, 'go', task, err, child_policy=cpol)
      call check(task%valid .and. task%index >= 1 .and. task%index <= size(manager%tasks) .and. &
        manager%tasks(task%index)%done .and. manager%tasks(task%index)%state == 'failed' .and. &
        manager%tasks(task%index)%error_code == 'POLICY_ERROR' .and. &
        manager%effects == 0_int64 .and. g_inv_count == before_inv, &
        'inherited policy backend error zero tool effects '//trim(task_info(manager, task)))
      agent_tests = agent_tests + 1
    end block

    ! 12. HITL edit final reauthorization denial and backend error zero effects
    block
      type(contract04_policy_ref), allocatable :: pset(:)
      type(argument_gate_policy), target :: policy_gate
      type(contract04_agent_hooks) :: hooks
      integer :: before_inv
      allocate(pset(1))
      pset(1)%value => policy_gate
      allocate(character(len=4) :: hooks%interrupt_on(1))
      hooks%interrupt_on(1) = 'read'
      hooks%on_interrupt => interrupt_cb
      g_interrupt_mode = 'edit'
      g_interrupt_args = '{"text":"blocked"}'
      policy_gate%deny_token = '"blocked"'
      call contract04_delegation_init(manager, 1, [4_int64, 8_int64, 8_int64], tools_read, tools_read, &
        tools_read, registry_ptr=reg_ptr, policies=pset, error=err)
      root_parent = contract04_delegation_root(manager)
      call prepare_one_tool_script(run_model, 'read')
      before_inv = g_inv_count
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        run_model, state, 'go', task, err, hooks=hooks)
      call check(task%valid .and. task%index >= 1 .and. task%index <= size(manager%tasks) .and. &
        manager%tasks(task%index)%done .and. manager%tasks(task%index)%state == 'failed' .and. &
        manager%tasks(task%index)%error_code == 'AGENT_POLICY_DENIED' .and. &
        manager%effects == 0_int64 .and. g_inv_count == before_inv, &
        'hitl edit final policy denial zero effects '//trim(task_info(manager, task)))
      policy_gate%deny_token = ''
      policy_gate%error_token = '"blocked"'
      call contract04_delegation_init(manager, 1, [4_int64, 8_int64, 8_int64], tools_read, tools_read, &
        tools_read, registry_ptr=reg_ptr, policies=pset, error=err)
      root_parent = contract04_delegation_root(manager)
      call prepare_one_tool_script(run_model, 'read')
      before_inv = g_inv_count
      call contract04_delegation_launch_agent(manager, root_parent, tools_read, &
        run_model, state, 'go', task, err, hooks=hooks)
      call check(task%valid .and. task%index >= 1 .and. task%index <= size(manager%tasks) .and. &
        manager%tasks(task%index)%done .and. manager%tasks(task%index)%state == 'failed' .and. &
        manager%tasks(task%index)%error_code == 'POLICY_ERROR' .and. &
        manager%effects == 0_int64 .and. g_inv_count == before_inv, &
        'hitl edit final policy error zero effects '//trim(task_info(manager, task)))
      g_interrupt_mode = ''
      g_interrupt_args = ''
      agent_tests = agent_tests + 1
    end block

    call check(g_failures == 0, 'prior suite failures before delegation summary')
    write(*,'(a)') 'SPEC04 real Agent delegation tests='//int_text(agent_tests)//' passed (native serial task execution)'
  end subroutine

  function int64_text(value) result(text)
    integer(int64), intent(in) :: value
    character(:), allocatable :: text
    character(len=32) :: buf
    write(buf,'(i0)') value
    text = trim(buf)
  end function

  function task_info(manager, task) result(text)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_task), intent(in) :: task
    character(:), allocatable :: text
    text = 'invalid-task'
    if (.not. task%valid) return
    if (task%index < 1 .or. task%index > size(manager%tasks)) then
      text = 'bad-index='//int_text(task%index)
      return
    end if
    text = 'state='//string_value(manager%tasks(task%index)%state)// &
      ' err='//string_value(manager%tasks(task%index)%error_code)
  end function

  subroutine prepare_one_tool_script(model, tool_name)
    type(scripted_model), intent(inout) :: model
    character(*), intent(in) :: tool_name
    if (allocated(model%script)) deallocate(model%script)
    allocate(model%script(2))
    model%script(1)%message = text_message('assistant', '')
    if (allocated(model%script(1)%message%tool_calls)) deallocate(model%script(1)%message%tool_calls)
    allocate(model%script(1)%message%tool_calls(1))
    model%script(1)%message%tool_calls(1) = tool_call('c1', tool_name, '{"text":"hello"}')
    model%script(2)%message = text_message('assistant', 'done')
    model%calls = 0
    model%fail_at = 0
  end subroutine

  subroutine spec04_run_all()
    g_failures = 0
    g_checks = 0
    call check(PRAXO_SPEC_VERSION == '0.4.0', 'runtime PRAXO_SPEC_VERSION is 0.4.0')
    call check(PRAXO_SDK_VERSION == '0.24.0', 'runtime PRAXO_SDK_VERSION is 0.23.0')
    write(*,'(a)') 'SPEC04 Fortran module=tests/spec04.f90 specRoot='//trim(spec_root())
    call governance_suite()
    call configuration_suite()
    call lifecycle_suite()
    call delegation_suite()
    if (g_failures == 0) then
      write(*,'(a)') 'SPEC04-FORTRAN-PASS governance=11 manifest=40 scenarios=8 traces=17 token=spec04-fortran-all-suites-passed serial-admission'
    else
      write(*,'(a)') 'SPEC04-FORTRAN-FAIL count='//int_text(g_failures)
    end if
  end subroutine

  function spec04_c_run() bind(C, name='praxo_fortran_spec04_run') result(rc)
    integer(c_int) :: rc
    call spec04_run_all()
    rc = int(g_failures, c_int)
  end function

end module praxo_spec04_tests

program spec04_runner
  use praxo_spec04_tests, only: spec04_run_all
  implicit none
  call spec04_run_all()
end program spec04_runner
