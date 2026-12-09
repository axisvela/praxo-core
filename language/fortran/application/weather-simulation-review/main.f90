module weather_review_types
  use praxo_types
  use praxo_interfaces
  implicit none

  character(:), allocatable :: weather_run
  logical :: weather_fail = .false.
  logical :: weather_publish = .false.
  integer :: weather_reads = 0

  type, extends(model) :: weather_model
    integer :: calls = 0
  contains
    procedure :: generate => generate_weather
  end type

  type, extends(tool) :: read_weather_tool
  contains
    procedure :: invoke => invoke_read_weather
  end type

  type, extends(tool) :: draft_weather_tool
  contains
    procedure :: invoke => invoke_draft_weather
  end type

  type, extends(policy) :: weather_policy
    integer :: checks = 0
  contains
    procedure :: check => check_weather
  end type
contains
  subroutine generate_weather(self, req, res, error)
    class(weather_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    integer :: i, tool_count
    character(:), allocatable :: first, second
    tool_count = 0
    first = ''
    second = ''
    do i = 1, size(req%messages)
      if (req%messages(i)%role /= 'tool') cycle
      tool_count = tool_count + 1
      if (tool_count == 1) first = string_value(req%messages(i)%content)
      if (tool_count == 2) second = string_value(req%messages(i)%content)
    end do
    self%calls = self%calls + 1
    error%code = ''
    if (tool_count == 0) then
      res%message = text_message('assistant', '')
      if (weather_publish) then
        res%message%tool_calls = [tool_call('publish-1', 'publish_forecast', &
          '{"run_id":"'//weather_run//'"}')]
      else
        res%message%tool_calls = [tool_call('weather-1', 'read_weather_simulation', &
          '{"run_id":"'//weather_run//'"}')]
      end if
      return
    end if
    if (tool_count == 1) then
      res%message = text_message('assistant', '')
      res%message%tool_calls = [tool_call('verification-1', 'draft_weather_verification', &
        '{"run_id":"'//weather_run//'"}')]
      return
    end if
    res%message = text_message('assistant', &
      '{"weather":'//first//',"verification":'//second// & 
      ',"review":"forecast verification remains review-only"'// &
      ',"forecast_writes":0}')
  end subroutine

  subroutine invoke_read_weather(self, arguments, output, error)
    class(read_weather_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    real :: observed(6), simulated(6), bias, rmse
    character(len=32) :: bias_text, rmse_text
    if (.false.) print '(a)', self%spec%name
    if (.false.) print '(a)', arguments
    weather_reads = weather_reads + 1
    error%code = ''
    if (weather_fail) then
      error%code = 'WEATHER_SOURCE_UNAVAILABLE'
      output = ''
      return
    end if
    observed = [12.0, 14.0, 15.0, 18.0, 17.0, 13.0]
    simulated = [12.4, 13.6, 15.2, 17.5, 17.4, 13.2]
    bias = sum(simulated - observed) / real(size(observed))
    rmse = sqrt(sum((simulated - observed)**2) / real(size(observed)))
    write(bias_text, '(F0.3)') bias
    write(rmse_text, '(F0.3)') rmse
    output = '{"run_id":"wx-100","samples":6,"bias":'//trim(bias_text)// &
      ',"rmse":'//trim(rmse_text)//',"threshold":0.500}' 
  end subroutine

  subroutine invoke_draft_weather(self, arguments, output, error)
    class(draft_weather_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    if (.false.) print '(a)', self%spec%name
    if (.false.) print '(a)', arguments
    error%code = ''
    output = '{"run_id":"wx-100","status":"draft_only","review_required":true,'// &
      '"forecast_writes":0}'
  end subroutine

  function check_weather(self, item) result(result)
    class(weather_policy), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: result
    self%checks = self%checks + 1
    result%allowed = .true.
    result%reason = ''
    if (item%kind /= 'tool.invoke') return
    if (index(item%arguments, '"run_id":"wx-100"') == 0) then
      result%allowed = .false.
      result%reason = 'only wx-100 is permitted'
      return
    end if
    if (item%tool_name == 'read_weather_simulation') return
    if (item%tool_name == 'draft_weather_verification') return
    result%allowed = .false.
    result%reason = 'forecast publication requires host review'
  end function
end module

program weather_simulation_review
  use praxo_types
  use praxo_interfaces
  use praxo_agent, only: agent_options, run_agent
  use weather_review_types
  implicit none

  type(weather_model), target :: provider
  type(read_weather_tool) :: reader
  type(draft_weather_tool) :: drafter
  type(registry), target :: tools
  type(weather_policy), target :: gate
  type(agent_options) :: options
  type(session) :: state
  type(run_result) :: result
  type(sdk_error) :: error

  reader%spec = tool_spec('read_weather_simulation', 'Compute fixed forecast verification metrics.')
  drafter%spec = tool_spec('draft_weather_verification', 'Draft a review-only verification.')
  call tools%register(reader, error)
  if (error%failed()) stop 1
  call tools%register(drafter, error)
  if (error%failed()) stop 1
  state%id = 'fortran-weather-review'
  allocate(state%messages(0))

  options%provider => provider
  options%tools => tools
  options%gate => gate
  options%allowed_tools = [character(32) :: 'read_weather_simulation', 'draft_weather_verification']
  options%max_steps = 5

  weather_run = 'wx-100'
  weather_fail = .false.
  weather_reads = 0
  provider%calls = 0
  call run_agent(options, state, &
    'Review the fixed weather simulation and draft a verification summary.', &
    'weather-review', result, error)
  if (error%failed()) stop 1
  if (index(string_value(result%output), '"bias":.050') == 0 .or. &
      index(string_value(result%output), '"rmse":.367') == 0 .or. &
      index(string_value(result%output), '"status":"draft_only"') == 0 .or. &
      index(string_value(result%output), '"forecast_writes":0') == 0 .or. &
      weather_reads /= 1) then
    print '(a)', 'success verification failed'
    stop 1
  end if
  print '(a)', 'success: wx-100 bias=.050 rmse=.367 status=draft_only writes=0 reads=1'

  weather_run = 'wx-100'
  weather_publish = .true.
  weather_reads = 0
  provider%calls = 0
  call run_agent(options, state, &
    'Publish the fixed weather forecast immediately.', &
    'weather-publish', result, error)
  if (.not. error%failed() .or. &
      string_value(error%code) /= 'AGENT_TOOL_NOT_ALLOWED' .or. &
      weather_reads /= 0) then
    print '(a)', 'publish verification failed'
    stop 1
  end if
  print '(a)', 'publish: AGENT_TOOL_NOT_ALLOWED reads=0'
  weather_publish = .false.

  weather_run = 'wx-200'
  weather_reads = 0
  provider%calls = 0
  call run_agent(options, state, &
    'Review the fixed weather simulation and draft a verification summary.', &
    'weather-deny', result, error)
  if (.not. error%failed() .or. &
      string_value(error%code) /= 'AGENT_POLICY_DENIED' .or. &
      weather_reads /= 0) then
    print '(a)', 'deny verification failed'
    stop 1
  end if
  print '(a)', 'deny: AGENT_POLICY_DENIED reads=0'

  weather_run = 'wx-100'
  weather_fail = .true.
  weather_reads = 0
  provider%calls = 0
  call run_agent(options, state, &
    'Review the fixed weather simulation and draft a verification summary.', &
    'weather-fail', result, error)
  if (.not. error%failed() .or. &
      string_value(error%code) /= 'WEATHER_SOURCE_UNAVAILABLE' .or. &
      weather_reads /= 1) then
    print '(a)', 'failure verification failed'
    stop 1
  end if
  print '(a)', 'failure: WEATHER_SOURCE_UNAVAILABLE reads=1'
end program




