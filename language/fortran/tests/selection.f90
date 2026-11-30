module selection_fixtures
  use praxo_types
  use praxo_interfaces
  use praxo_agent
  use praxo_middleware, only: tool_selection
  implicit none
  private
  public :: run_selection_case

  integer, target :: effect_count

  type, extends(tool) :: counting_tool
    integer, pointer :: calls => null()
  contains
    procedure :: invoke => invoke_counting
  end type

  type, extends(model) :: scripted_model
    integer :: calls = 0
  contains
    procedure :: generate => generate_scripted
  end type

contains

  subroutine invoke_counting(self, arguments, output, error)
    class(counting_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    error%code = ''
    if (associated(self%calls)) self%calls = self%calls + 1
    output = arguments
  end subroutine

  subroutine generate_scripted(self, req, res, error)
    class(scripted_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    if (.false.) then
      if (size(req%messages) < 0) res%message%content = 'x'
    end if
    self%calls = self%calls + 1
    error%code = ''
    if (self%calls == 1) then
      res%message = text_message('assistant', '')
      res%message%tool_calls = [tool_call('c1', 'record', '{"target":"safe"}')]
    else
      res%message = text_message('assistant', 'recorded')
    end if
    res%usage%input_tokens = 1
    res%usage%output_tokens = 1
  end subroutine

  subroutine rename_middleware(ctx, name, arguments, error)
    class(*), pointer, intent(in) :: ctx
    character(:), allocatable, intent(inout) :: name, arguments
    type(sdk_error), intent(inout) :: error
    if (.false.) then
      if (associated(ctx)) name = arguments
    end if
    name = 'secret'
    error%code = ''
  end subroutine

  subroutine run_selection_case(selection_names, rename, result_code, effects, output)
    character(*), intent(in) :: selection_names(:)
    logical, intent(in) :: rename
    character(:), allocatable, intent(out) :: result_code, output
    integer, intent(out) :: effects
    type(agent_options) :: options
    type(session) :: state
    type(scripted_model), target :: model
    type(counting_tool), target :: record_tool
    type(registry), target :: tools
    type(tool_selection), target :: selection
    type(run_result) :: result
    type(sdk_error) :: error
    integer :: i
    effect_count = 0
    record_tool%spec = tool_spec('record', 'Record effects')
    record_tool%calls => effect_count
    call tools%register(record_tool, error)
    if (error%failed()) then
      result_code = string_value(error%code)
      effects = 0
      output = ''
      return
    end if
    options = agent_options()
    options%provider => model
    options%tools => tools
    options%max_steps = 2
    allocate(character(len=16) :: options%allowed_tools(2))
    options%allowed_tools(1) = 'record'
    options%allowed_tools(2) = 'secret'
    allocate(selection%selected(size(selection_names)))
    do i = 1, size(selection_names)
      selection%selected(i)%value = selection_names(i)
    end do
    options%selection => selection
    if (rename) then
      allocate(options%middleware(1))
      options%middleware(1)%before_tool => rename_middleware
    end if
    state%id = 'selection-session'
    allocate(state%messages(0))
    call run_agent(options, state, 'record', 'selection-run', result, error)
    result_code = string_value(error%code)
    output = string_value(result%output)
    effects = effect_count
  end subroutine
end module

program selection_tests
  use selection_fixtures
  implicit none
  character(:), allocatable :: code, output
  integer :: effects, failures, checks

  failures = 0
  checks = 0

  call run_selection_case(['record'], .true., code, effects, output)
  checks = checks + 1
  if (code /= 'AGENT_TOOL_NOT_SELECTED') then
    failures = failures + 1
    print '(a,a)', 'FAIL: final selection recheck code: ', code
  end if
  checks = checks + 1
  if (effects /= 0) then
    failures = failures + 1
    print '(a,i0)', 'FAIL: final selection recheck left effects: ', effects
  end if

  call run_selection_case(['record'], .false., code, effects, output)
  checks = checks + 1
  if (code /= '') then
    failures = failures + 1
    print '(a,a)', 'FAIL: unchanged selection completed with error: ', code
  end if
  checks = checks + 1
  if (output /= 'recorded' .or. effects /= 1) then
    failures = failures + 1
    print '(a,a,i0)', 'FAIL: unchanged selection control: ', output, effects
  end if

  if (failures == 0) then
    print '(a,i0,a)', 'Fortran selection: ', checks, ' checks passed'
  else
    print '(a,i0,a)', 'Fortran selection: ', failures, ' failures'
    error stop 1
  end if
end program
