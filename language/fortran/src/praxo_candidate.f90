module praxo_candidate
  use praxo_types
  use praxo_interfaces
  use praxo_agent
  use praxo_candidate_errors
  implicit none
  private
  public :: PRAXO_CANDIDATE_VERSION, PRAXO_CANDIDATE_TARGET_SPEC_VERSION
  public :: candidate_options, candidate_runner, candidate_run
  public :: candidate_run_failed_event

  character(*), parameter :: PRAXO_CANDIDATE_VERSION = '0.15.0'
  character(*), parameter :: PRAXO_CANDIDATE_TARGET_SPEC_VERSION = '0.3.0'

  type :: candidate_options
    type(agent_options) :: base
    logical :: allow_no_policy = .false.
    logical :: allow_all_tools = .false.
    logical :: scope_provided = .false.
    logical :: scope_snapshot = .false.
    character(:), allocatable :: scope(:)
  contains
    procedure :: all_registered_tools => candidate_all_registered
  end type

  type :: candidate_runner
    type(candidate_options) :: options
  contains
    procedure :: init => candidate_runner_init
    procedure :: run => candidate_runner_run
  end type

  type, extends(model) :: candidate_model
    class(model), pointer :: inner => null()
    type(candidate_failure), pointer :: recorded => null()
    logical :: has_failure = .false.
  contains
    procedure :: generate => candidate_model_generate
    procedure :: generate_stream => candidate_model_stream
  end type
contains
  subroutine candidate_runner_init(self, options)
    class(candidate_runner), intent(out) :: self
    type(candidate_options), intent(in) :: options
    self%options = options
    if (associated(options%base%tools)) then
      allocate(self%options%base%tools)
      self%options%base%tools = options%base%tools
    else
      nullify(self%options%base%tools)
    end if
    if (self%options%allow_all_tools .and. .not. self%options%scope_provided) then
      self%options%scope = snapshot_names(self%options%base%tools)
      self%options%scope_snapshot = .true.
    end if
  end subroutine

  subroutine candidate_runner_run(self, state, prompt, run_id, result, failure)
    class(candidate_runner), intent(in) :: self
    type(session), intent(in) :: state
    character(*), intent(in) :: prompt, run_id
    type(run_result), intent(out) :: result
    type(candidate_failure), intent(out) :: failure
    call candidate_run(self%options, state, prompt, run_id, result, failure)
  end subroutine

  subroutine candidate_all_registered(self)
    class(candidate_options), intent(inout) :: self
    self%scope = snapshot_names(self%base%tools)
    self%scope_provided = .true.
    self%scope_snapshot = .true.
  end subroutine

  subroutine candidate_run(options, state, prompt, run_id, result, failure)
    type(candidate_options), intent(in) :: options
    type(session), intent(in) :: state
    character(*), intent(in) :: prompt, run_id
    type(run_result), intent(out) :: result
    type(candidate_failure), intent(out) :: failure
    type(agent_options) :: effective
    type(registry), target :: bound_tools
    type(sdk_error) :: error
    type(candidate_failure), target :: recorded
    type(candidate_model), target :: wrapper
    character(:), allocatable :: names(:)
    logical :: accepted
    integer :: i

    call candidate_failure_init(failure)
    result%run_id = run_id
    result%output = ''
    result%steps = 0
    result%usage%input_tokens = 0
    result%usage%output_tokens = 0

    if (.not. associated(options%base%provider)) then
      accepted = candidate_boundary('run.validate.model', failure)
      return
    end if
    if (.not. associated(options%base%gate)) then
      if (.not. options%allow_no_policy .or. options%base%require_policy) then
        accepted = candidate_boundary('run.validate.policy', failure)
        return
      end if
    end if
    if (options%allow_all_tools .and. options%scope_provided) then
      accepted = candidate_boundary('run.validate', failure)
      return
    end if
    if (.not. options%scope_provided) then
      if (.not. options%allow_all_tools .or. options%base%require_tool_scope) then
        accepted = candidate_boundary('run.validate.scope', failure)
        return
      end if
    end if
    if (options%scope_provided) then
      if (allocated(options%scope)) then
        if (.not. valid_scope(options%scope)) then
          accepted = candidate_boundary('run.validate', failure)
          return
        end if
        names = copy_names(options%scope)
      else
        names = empty_names()
      end if
    else if (options%scope_snapshot) then
      if (allocated(options%scope)) then
        names = copy_names(options%scope)
      else
        names = empty_names()
      end if
      if (.not. valid_scope(names)) then
        accepted = candidate_boundary('run.validate', failure)
        return
      end if
    else
      names = snapshot_names(options%base%tools)
      if (.not. valid_scope(names)) then
        accepted = candidate_boundary('run.validate', failure)
        return
      end if
    end if

    effective = options%base
    if (associated(options%base%tools)) then
      bound_tools = options%base%tools
      effective%tools => bound_tools
    end if
    call set_effective_scope(effective, names, options%base%allowed_tools)
    effective%require_policy = .false.
    effective%require_tool_scope = .false.

    call candidate_failure_init(recorded)
    wrapper%inner => options%base%provider
    wrapper%recorded => recorded
    wrapper%has_failure = .false.
    effective%provider => wrapper

    call run_agent(effective, state, prompt, run_id, result, error)
    if (error%failed()) then
      if (wrapper%has_failure) then
        failure = recorded
      else
        accepted = candidate_classify(error%code, boundary_for_code(error%code), failure)
      end if
      if (allocated(error%secondary)) then
        do i = 1, size(error%secondary)
          call candidate_failure_add_secondary(failure, error%secondary(i))
        end do
      end if
    end if
  end subroutine

  subroutine candidate_model_generate(self, req, res, error)
    class(candidate_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    type(candidate_failure) :: classified
    logical :: accepted
    error%code = ''
    if (.not. associated(self%inner)) then
      error%code = 'AGENT_MODEL_FAILED'
    else
      call self%inner%generate(req, res, error)
    end if
    if (.not. error%failed()) return
    if (.not. associated(self%recorded)) return
    accepted = candidate_classify(error%code, 'model.generate', classified)
    self%recorded = classified
    self%has_failure = .true.
    error%code = classified%code
  end subroutine

  subroutine candidate_model_stream(self, req, on_delta, ctx, res, error)
    class(candidate_model), intent(inout) :: self
    type(request), intent(in) :: req
    procedure(delta_interface) :: on_delta
    class(*), pointer, intent(in) :: ctx
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    type(candidate_failure) :: classified
    logical :: accepted
    error%code = ''
    if (.not. associated(self%inner)) then
      error%code = 'AGENT_MODEL_FAILED'
    else
      call self%inner%generate_stream(req, on_delta, ctx, res, error)
    end if
    if (.not. error%failed()) return
    if (.not. associated(self%recorded)) return
    accepted = candidate_classify(error%code, 'model.stream', classified)
    self%recorded = classified
    self%has_failure = .true.
    error%code = classified%code
  end subroutine

  function valid_scope(names) result(valid)
    character(*), intent(in) :: names(:)
    logical :: valid
    integer :: index
    valid = .true.
    do index = 1, size(names)
      if (len_trim(names(index)) == 0) then
        valid = .false.
        return
      end if
    end do
  end function

  function empty_names() result(names)
    character(:), allocatable :: names(:)
    allocate(character(len=1) :: names(0))
  end function

  function copy_names(source) result(names)
    character(*), intent(in) :: source(:)
    character(:), allocatable :: names(:)
    integer :: width
    width = 1
    if (size(source) > 0) width = maxval(len_trim(source))
    if (width < 1) width = 1
    allocate(character(len=width) :: names(size(source)))
    names = source
  end function

  function snapshot_names(registry_ptr) result(names)
    type(registry), pointer, intent(in) :: registry_ptr
    character(:), allocatable :: names(:)
    type(tool_spec), allocatable :: specs(:)
    integer :: index, width
    if (.not. associated(registry_ptr)) then
      allocate(character(len=1) :: names(0))
      return
    end if
    specs = registry_ptr%specs()
    width = 1
    do index = 1, size(specs)
      width = max(width, len_trim(specs(index)%name))
    end do
    if (width < 1) width = 1
    allocate(character(len=width) :: names(size(specs)))
    do index = 1, size(specs)
      names(index) = specs(index)%name
    end do
  end function

  logical function scope_allows(legacy, name) result(matches)
    character(:), allocatable, intent(in) :: legacy(:)
    character(*), intent(in) :: name
    integer :: index
    matches = .false.
    do index = 1, size(legacy)
      if (trim(legacy(index)) == trim(name)) then
        matches = .true.
        return
      end if
    end do
  end function

  subroutine set_effective_scope(effective, names, legacy)
    type(agent_options), intent(inout) :: effective
    character(*), intent(in) :: names(:)
    character(:), allocatable, intent(in), optional :: legacy(:)
    integer :: index, count, width
    logical :: restrict
    restrict = .false.
    if (present(legacy)) then
      if (allocated(legacy)) restrict = size(legacy) > 0
    end if
    count = 0
    width = 1
    do index = 1, size(names)
      if (len_trim(names(index)) == 0) cycle
      if (restrict) then
        if (.not. scope_allows(legacy, names(index))) cycle
      end if
      count = count + 1
      width = max(width, len_trim(names(index)))
    end do
    if (allocated(effective%allowed_tools)) deallocate(effective%allowed_tools)
    allocate(character(len=width) :: effective%allowed_tools(count))
    count = 0
    do index = 1, size(names)
      if (len_trim(names(index)) == 0) cycle
      if (restrict) then
        if (.not. scope_allows(legacy, names(index))) cycle
      end if
      count = count + 1
      effective%allowed_tools(count) = names(index)
    end do
  end subroutine

  function boundary_for_code(code) result(boundary)
    character(*), intent(in) :: code
    character(:), allocatable :: boundary
    boundary = 'run.execute'
    select case (trim(code))
    case ('AGENT_POLICY_DENIED', 'AGENT_POLICY_FAILED')
      boundary = 'policy.authorize'
    case ('AGENT_TOOL_NOT_ALLOWED', 'AGENT_TOOL_NOT_SELECTED', 'TOOL_ARGUMENTS_INVALID')
      boundary = 'tool.authorize'
    case ('AGENT_APPROVAL_DENIED', 'AGENT_INTERRUPT_UNHANDLED', 'AGENT_INTERRUPT_DECISION_INVALID')
      boundary = 'approval.decide'
    case ('TOOL_NOT_FOUND')
      boundary = 'tool.resolve'
    case ('TOOL_RESULT', 'AGENT_OFFLOAD')
      boundary = 'tool.result'
    case ('TOOL_INVOCATION_FAILED')
      boundary = 'tool.invoke'
    case ('AGENT_CONTEXT_BUDGET')
      boundary = 'context.prepare'
    case ('AGENT_MODEL_REQUIRED', 'AGENT_POLICY_REQUIRED', 'AGENT_TOOL_SCOPE_REQUIRED', 'AGENT_INVALID_OPTIONS', 'MODEL_CONFIG')
      boundary = 'run.validate'
    case ('MODEL_RESPONSE', 'MODEL_HTTP', 'AGENT_MODEL_FAILED', 'AGENT_MODEL_CALL_LIMIT')
      boundary = 'model.generate'
    case ('MODEL_STREAM', 'AGENT_STREAM')
      boundary = 'model.stream'
    case ('MODEL_OPERATION_UNSUPPORTED')
      boundary = 'model.unsupported'
    case ('POLICY_ERROR')
      boundary = 'policy.authorize'
    case ('MIDDLEWARE_FAILED', 'AGENT_MIDDLEWARE', 'AGENT_STRUCTURED_OUTPUT')
      boundary = 'middleware.invoke'
    case ('HOOK_FAILED')
      boundary = 'hook.invoke'
    case ('SINK_DELIVERY_FAILED')
      boundary = 'sink.emit'
    case ('STREAM_DELIVERY_FAILED')
      boundary = 'stream.deliver'
    case ('EXECUTION_CLEANUP_FAILED')
      boundary = 'run.cleanup'
    end select
  end function

  function candidate_run_failed_event(failure, session_id, run_id) result(item)
    type(candidate_failure), intent(in) :: failure
    character(*), intent(in) :: session_id, run_id
    type(event) :: item
    item = event('run.failed', session_id, run_id, '', candidate_projection(failure))
  end function
end module
