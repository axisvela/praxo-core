module praxo_contract04_delegation_agent
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, action, decision, request, response, run_result, session
  use praxo_types, only: string_value
  use praxo_interfaces, only: model, tool, policy, registry
  use praxo_agent_types, only: agent_options
  use praxo_agent, only: run_agent
  use praxo_contract04_delegation_types
  use praxo_contract04_delegation, only: contract04_delegation_admit, &
    contract04_delegation_call, contract04_delegation_authorize_code, &
    contract04_delegation_reject_code, contract04_delegation_cancel
  implicit none
  private
  public :: contract04_delegation_launch_agent, contract04_delegation_run
  public :: contract04_delegation_task_state, contract04_delegation_task_done
  public :: contract04_delegation_task_error, contract04_delegation_task_result
  public :: contract04_delegation_task_parent, contract04_delegation_pause
  public :: contract04_delegation_resume

  type, extends(model) :: budget_model
    type(contract04_delegation_manager), pointer :: manager => null()
    type(contract04_parent) :: node
    class(model), pointer :: inner => null()
  contains
    procedure :: generate => generate_budget
  end type

  type, extends(tool) :: budget_tool
    type(contract04_delegation_manager), pointer :: manager => null()
    type(contract04_parent) :: node
    integer :: tool_index = 0
    character(:), allocatable :: tool_name
    character(:), allocatable :: session_id
  contains
    procedure :: invoke => invoke_budget
  end type

  type, extends(policy) :: delegation_gate
    type(contract04_delegation_manager), pointer :: manager => null()
    type(contract04_parent) :: node
  contains
    procedure :: check => check_gate
  end type

  type :: cancel_context
    type(contract04_delegation_manager), pointer :: manager => null()
    type(contract04_parent) :: node
  end type
contains
  subroutine contract04_delegation_launch_agent(manager, parent, tools, provider, &
      run_session, prompt, task, error, hooks, child_policy)
    type(contract04_delegation_manager), target, intent(inout) :: manager
    type(contract04_parent), intent(in) :: parent
    character(:), allocatable, intent(in) :: tools(:)
    class(model), target, intent(inout) :: provider
    type(session), intent(in) :: run_session
    character(*), intent(in) :: prompt
    type(contract04_task), intent(out) :: task
    type(sdk_error), intent(out) :: error
    type(contract04_agent_hooks), intent(in), optional :: hooks
    type(contract04_policy_ref), intent(in), optional :: child_policy
    type(contract04_admission) :: admission
    type(contract04_task_record) :: record
    type(contract04_task_record), allocatable :: expanded(:)
    integer :: count
    error%code = ''
    task%valid = .false.
    if (present(child_policy)) then
      call contract04_delegation_admit(manager, parent, tools, child_policy=child_policy, &
        result=admission)
    else
      call contract04_delegation_admit(manager, parent, tools, result=admission)
    end if
    if (admission%outcome /= 'admitted') then
      error%code = contract04_delegation_reject_code(admission%outcome, 'childRuns')
      error%message = 'governed delegation '//admission%outcome
      return
    end if
    record%active = .true.
    record%done = .false.
    record%state = 'queued'
    record%parent = admission%parent
    record%provider => provider
    record%run_session = run_session
    record%prompt = prompt
    if (present(hooks)) record%hooks = hooks
    record%error_code = ''
    count = size(manager%tasks)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = manager%tasks
    expanded(count + 1) = record
    call move_alloc(expanded, manager%tasks)
    task%manager_id = manager%id
    task%index = count + 1
    task%valid = .true.
    if (.not. manager%paused) call execute_task(manager, count + 1)
  end subroutine

  subroutine contract04_delegation_pause(manager)
    type(contract04_delegation_manager), intent(inout) :: manager
    manager%paused = .true.
  end subroutine

  subroutine contract04_delegation_resume(manager)
    type(contract04_delegation_manager), target, intent(inout) :: manager
    integer :: i
    manager%paused = .false.
    do i = 1, size(manager%tasks)
      if (.not. manager%tasks(i)%active) cycle
      if (manager%tasks(i)%done) cycle
      if (manager%tasks(i)%state /= 'queued') cycle
      call execute_task(manager, i)
    end do
  end subroutine

  subroutine execute_task(manager, index)
    type(contract04_delegation_manager), target, intent(inout) :: manager
    integer, intent(in) :: index
    type(sdk_error) :: error
    if (.not. manager%tasks(index)%active) return
    if (manager%tasks(index)%done) return
    if (manager%nodes(manager%tasks(index)%parent%node_index)%cancelled) then
      manager%tasks(index)%state = 'cancelled'
      manager%tasks(index)%error_code = 'AGENT_CANCELLED'
      manager%tasks(index)%result%output = ''
      manager%tasks(index)%result%steps = 0
      manager%tasks(index)%done = .true.
      return
    end if
    manager%tasks(index)%state = 'running'
    call contract04_delegation_run(manager, manager%tasks(index)%parent, &
      manager%tasks(index)%provider, manager%tasks(index)%run_session, &
      manager%tasks(index)%prompt, manager%tasks(index)%result, error, &
      manager%tasks(index)%hooks)
    if (manager%nodes(manager%tasks(index)%parent%node_index)%cancelled .or. &
        error%code == 'AGENT_CANCELLED') then
      manager%tasks(index)%state = 'cancelled'
      manager%tasks(index)%error_code = 'AGENT_CANCELLED'
      manager%tasks(index)%result%output = ''
      manager%tasks(index)%result%steps = 0
    else if (error%failed()) then
      manager%tasks(index)%state = 'failed'
      manager%tasks(index)%error_code = string_value(error%code)
    else
      manager%tasks(index)%state = 'completed'
      manager%tasks(index)%error_code = string_value(error%code)
    end if
    manager%tasks(index)%done = .true.
  end subroutine

  function contract04_delegation_task_state(manager, task) result(state)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_task), intent(in) :: task
    character(:), allocatable :: state
    state = 'invalid'
    if (.not. task%valid) return
    if (task%manager_id /= manager%id) return
    if (task%index < 1 .or. task%index > size(manager%tasks)) return
    state = string_value(manager%tasks(task%index)%state)
  end function

  logical function contract04_delegation_task_done(manager, task) result(done)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_task), intent(in) :: task
    done = .false.
    if (.not. task%valid) return
    if (task%manager_id /= manager%id) return
    if (task%index < 1 .or. task%index > size(manager%tasks)) return
    done = manager%tasks(task%index)%done
  end function

  function contract04_delegation_task_error(manager, task) result(code)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_task), intent(in) :: task
    character(:), allocatable :: code
    code = ''
    if (.not. task%valid) return
    if (task%manager_id /= manager%id) return
    if (task%index < 1 .or. task%index > size(manager%tasks)) return
    code = string_value(manager%tasks(task%index)%error_code)
  end function

  function contract04_delegation_task_result(manager, task) result(result)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_task), intent(in) :: task
    type(run_result) :: result
    if (.not. task%valid) return
    if (task%manager_id /= manager%id) return
    if (task%index < 1 .or. task%index > size(manager%tasks)) return
    result = manager%tasks(task%index)%result
  end function

  function contract04_delegation_task_parent(manager, task) result(parent)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_task), intent(in) :: task
    type(contract04_parent) :: parent
    parent%valid = .false.
    if (.not. task%valid) return
    if (task%manager_id /= manager%id) return
    if (task%index < 1 .or. task%index > size(manager%tasks)) return
    parent = manager%tasks(task%index)%parent
  end function

  subroutine contract04_delegation_run(manager, node, provider, run_session, prompt, &
      result, error, hooks)
    type(contract04_delegation_manager), target, intent(inout) :: manager
    type(contract04_parent), intent(in) :: node
    class(model), pointer, intent(in) :: provider
    type(session), intent(in) :: run_session
    character(*), intent(in) :: prompt
    type(run_result), intent(out) :: result
    type(sdk_error), intent(out) :: error
    type(contract04_agent_hooks), intent(in), optional :: hooks
    type(agent_options) :: options
    type(registry), target :: tools_registry
    type(budget_model), target :: model_wrapper
    type(delegation_gate), target :: gate_policy
    type(budget_tool) :: wrapper_tool
    type(cancel_context), target :: cancel_state
    type(sdk_error) :: register_error
    integer :: i, j, idx, count
    error%code = ''
    if (.not. node%valid .or. node%manager_id /= manager%id) then
      error%code = 'AGENT_INVALID_OPTIONS'
      error%message = 'governed delegation parent-denied'
      return
    end if
    if (.not. associated(provider)) then
      error%code = 'AGENT_INVALID_OPTIONS'
      error%message = 'model is required'
      return
    end if
    model_wrapper%manager => manager
    model_wrapper%node = node
    model_wrapper%inner => provider
    gate_policy%manager => manager
    gate_policy%node = node
    do i = 1, size(manager%nodes(node%node_index)%tools)
      idx = 0
      do j = 1, size(manager%frozen_tools)
        if (manager%frozen_tools(j)%name == manager%nodes(node%node_index)%tools(i)) then
          idx = j
          exit
        end if
      end do
      if (idx == 0) cycle
      wrapper_tool%manager => manager
      wrapper_tool%node = node
      wrapper_tool%tool_index = idx
      wrapper_tool%tool_name = trim(manager%nodes(node%node_index)%tools(i))
      wrapper_tool%session_id = string_value(run_session%id)
      wrapper_tool%spec = manager%frozen_tools(idx)%value%spec
      wrapper_tool%spec%name = wrapper_tool%tool_name
      call tools_registry%register(wrapper_tool, register_error)
    end do
    options = agent_options()
    options%provider => model_wrapper
    options%tools => tools_registry
    options%gate => gate_policy
    options%require_policy = .true.
    options%require_tool_scope = .false.
    options%max_steps = 8
    count = size(manager%nodes(node%node_index)%tools)
    allocate(character(len=256) :: options%allowed_tools(count))
    do i = 1, count
      options%allowed_tools(i) = trim(manager%nodes(node%node_index)%tools(i))
    end do
    cancel_state%manager => manager
    cancel_state%node = node
    options%cancelled => cancellation_hook
    options%cancel_ctx => cancel_state
    if (present(hooks)) then
      if (allocated(hooks%interrupt_on)) options%interrupt_on = hooks%interrupt_on
      if (associated(hooks%on_interrupt)) options%on_interrupt => hooks%on_interrupt
      if (associated(hooks%interrupt_ctx)) options%interrupt_ctx => hooks%interrupt_ctx
    end if
    call run_agent(options, run_session, prompt, 'delegated-run', result, error)
  end subroutine

  subroutine generate_budget(self, req, res, error)
    class(budget_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: outcome
    error%code = ''
    outcome = contract04_delegation_call(self%manager, self%node, 'modelCalls')
    if (outcome /= 'dispatched') then
      error%code = contract04_delegation_reject_code(outcome, 'modelCalls')
      error%message = 'governed delegation '//outcome
      return
    end if
    call self%inner%generate(req, res, error)
  end subroutine

  subroutine invoke_budget(self, arguments, output, error)
    class(budget_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    type(action) :: call_action
    character(:), allocatable :: outcome, copy_args
    error%code = ''
    output = ''
    copy_args = arguments
    call_action%kind = 'tool.invoke'
    call_action%session_id = self%session_id
    call_action%tool_name = self%tool_name
    call_action%arguments = copy_args
    outcome = contract04_delegation_call(self%manager, self%node, 'toolCalls', &
      self%tool_name, call_action, .true.)
    if (outcome /= 'dispatched') then
      error%code = contract04_delegation_reject_code(outcome, 'toolCalls')
      error%message = 'governed delegation '//outcome
      return
    end if
    call self%manager%frozen_tools(self%tool_index)%value%invoke(copy_args, output, error)
  end subroutine

  function check_gate(self, item) result(verdict)
    class(delegation_gate), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: verdict
    character(:), allocatable :: unit, name, outcome
    unit = 'modelCalls'
    if (string_value(item%kind) == 'tool.invoke') unit = 'toolCalls'
    name = string_value(item%tool_name)
    outcome = contract04_delegation_authorize_code(self%manager, self%node, unit, name, item, .true.)
    verdict%allowed = .false.
    verdict%reason = 'denied'
    if (outcome == 'allowed' .or. outcome == 'cancelled') then
      verdict%allowed = .true.
      verdict%reason = ''
    else if (outcome == 'policy-error') then
      verdict%reason = 'POLICY_ERROR'
    end if
  end function

  logical function cancellation_hook(ctx) result(cancelled)
    class(*), pointer, intent(in) :: ctx
    cancelled = .false.
    select type(c => ctx)
    type is (cancel_context)
      if (associated(c%manager)) then
        cancelled = c%manager%nodes(c%node%node_index)%cancelled
      end if
    end select
  end function
end module
