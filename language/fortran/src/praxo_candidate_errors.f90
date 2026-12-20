module praxo_candidate_errors
  implicit none
  private
  public :: candidate_failure, candidate_boundary, candidate_classify
  public :: candidate_failure_init, candidate_projection
  public :: candidate_failure_add_secondary

  type :: candidate_failure
    character(:), allocatable :: code, category, operation, cause
    character(:), allocatable :: secondary(:)
  contains
    procedure :: failed => candidate_failure_failed
  end type

  type :: code_definition
    character(len=40) :: code
    character(len=16) :: category
    character(len=20) :: op1, op2, op3, op4
  end type

  type :: boundary_definition
    character(len=24) :: boundary
    character(len=40) :: code
    character(len=16) :: category
    character(len=20) :: operation
  end type

  type(code_definition), parameter :: KNOWN(63) = [ &
    code_definition('AGENT_MAX_STEPS', 'resource', 'run.execute', '', '', ''), &
    code_definition('AGENT_MAX_TOKENS', 'resource', 'run.execute', '', '', ''), &
    code_definition('AGENT_APPROVAL_DENIED', 'governance', 'approval.decide', 'tool.authorize', '', ''), &
    code_definition('AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide', '', '', ''), &
    code_definition('AGENT_CONTEXT_BUDGET', 'resource', 'context.prepare', '', '', ''), &
    code_definition('AGENT_SUBAGENT_UPDATE_UNSUPPORTED', 'lifecycle', 'subagent.update', '', '', ''), &
    code_definition('AGENT_RUBRIC_FAILED', 'governance', 'evaluation.grade', '', '', ''), &
    code_definition('AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide', '', '', ''), &
    code_definition('AGENT_MODEL_CALL_LIMIT', 'resource', 'model.generate', 'model.stream', '', ''), &
    code_definition('AGENT_TOOL_CALL_LIMIT', 'resource', 'tool.invoke', '', '', ''), &
    code_definition('AGENT_STRUCTURED_OUTPUT', 'model', 'model.generate', 'model.stream', 'middleware.invoke', ''), &
    code_definition('AGENT_TOOL_NOT_SELECTED', 'governance', 'tool.authorize', '', '', ''), &
    code_definition('CHECKPOINT_TYPE_NOT_ALLOWED', 'governance', 'checkpoint.decode', '', '', ''), &
    code_definition('HTTP_BODY_TOO_LARGE', 'resource', 'http.read', '', '', ''), &
    code_definition('PLUGIN_NOT_ACTIVE', 'lifecycle', 'plugin.transition', '', '', ''), &
    code_definition('PLUGIN_INVALID_TRANSITION', 'lifecycle', 'plugin.transition', '', '', ''), &
    code_definition('PLUGIN_DRAIN_TIMEOUT', 'lifecycle', 'plugin.drain', '', '', ''), &
    code_definition('PLUGIN_DRAIN_CANCELED', 'lifecycle', 'plugin.drain', '', '', ''), &
    code_definition('PLUGIN_INFLIGHT_UNDERFLOW', 'internal', 'plugin.release', '', '', ''), &
    code_definition('AGENT_ABORTED', 'lifecycle', 'run.execute', '', '', ''), &
    code_definition('AGENT_CANCELLED', 'lifecycle', 'run.execute', 'model.generate', 'model.stream', 'tool.invoke'), &
    code_definition('AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', '', '', ''), &
    code_definition('AGENT_POLICY_DENIED', 'governance', 'policy.authorize', '', '', ''), &
    code_definition('AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize', '', '', ''), &
    code_definition('POLICY_ERROR', 'governance', 'policy.authorize', 'run.validate', '', ''), &
    code_definition('TOOL_NOT_FOUND', 'tool', 'tool.resolve', '', '', ''), &
    code_definition('AGENT_MIDDLEWARE', 'internal', 'middleware.invoke', '', '', ''), &
    code_definition('AGENT_STREAM', 'lifecycle', 'model.stream', 'stream.deliver', '', ''), &
    code_definition('MODEL_CONFIG', 'configuration', 'run.validate', '', '', ''), &
    code_definition('MODEL_HTTP', 'transport', 'model.generate', 'model.stream', '', ''), &
    code_definition('MODEL_RESPONSE', 'model', 'model.generate', 'model.stream', '', ''), &
    code_definition('MODEL_STREAM', 'model', 'model.stream', '', '', ''), &
    code_definition('TOOL_RESULT', 'tool', 'tool.result', '', '', ''), &
    code_definition('AGENT_OFFLOAD', 'internal', 'tool.result', '', '', ''), &
    code_definition('PRAXO_ERROR', 'internal', 'run.execute', '', '', ''), &
    code_definition('CHECKPOINT_ERROR', 'lifecycle', 'checkpoint.store', '', '', ''), &
    code_definition('PLUGIN_INVALID_MANIFEST', 'configuration', 'plugin.validate', '', '', ''), &
    code_definition('MCP_ERROR', 'transport', 'mcp.call', '', '', ''), &
    code_definition('MCP_PROTOCOL', 'transport', 'mcp.call', '', '', ''), &
    code_definition('MCP_TRANSPORT', 'transport', 'mcp.call', '', '', ''), &
    code_definition('MCP_HANDSHAKE', 'transport', 'mcp.call', '', '', ''), &
    code_definition('MCP_PAGINATION', 'transport', 'mcp.call', '', '', ''), &
    code_definition('MCP_DUPLICATE_TOOL', 'configuration', 'mcp.call', '', '', ''), &
    code_definition('MCP_TOOL_ERROR', 'tool', 'mcp.call', '', '', ''), &
    code_definition('MCP_RPC', 'transport', 'mcp.call', '', '', ''), &
    code_definition('MCP_TIMEOUT', 'transport', 'mcp.call', '', '', ''), &
    code_definition('MCP_CLOSED', 'lifecycle', 'mcp.call', '', '', ''), &
    code_definition('MCP_CANCELLED', 'lifecycle', 'mcp.call', '', '', ''), &
    code_definition('AGENT_MODEL_REQUIRED', 'configuration', 'run.validate', '', '', ''), &
    code_definition('AGENT_POLICY_REQUIRED', 'configuration', 'run.validate', '', '', ''), &
    code_definition('AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate', '', '', ''), &
    code_definition('AGENT_POLICY_FAILED', 'governance', 'policy.authorize', '', '', ''), &
    code_definition('AGENT_MODEL_FAILED', 'model', 'model.generate', 'model.stream', '', ''), &
    code_definition('MODEL_OPERATION_UNSUPPORTED', 'model', 'model.generate', 'model.stream', '', ''), &
    code_definition('TOOL_ARGUMENTS_INVALID', 'tool', 'tool.validate', '', '', ''), &
    code_definition('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke', '', '', ''), &
    code_definition('AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute', 'model.generate', 'model.stream', 'tool.invoke'), &
    code_definition('MIDDLEWARE_FAILED', 'internal', 'middleware.invoke', '', '', ''), &
    code_definition('HOOK_FAILED', 'internal', 'hook.invoke', '', '', ''), &
    code_definition('SINK_DELIVERY_FAILED', 'transport', 'sink.emit', '', '', ''), &
    code_definition('STREAM_DELIVERY_FAILED', 'transport', 'stream.deliver', '', '', ''), &
    code_definition('EXECUTION_CLEANUP_FAILED', 'lifecycle', 'run.cleanup', '', '', ''), &
    code_definition('EXECUTION_INTERNAL', 'internal', 'run.execute', '', '', '') &
  ]

  type(boundary_definition), parameter :: BOUNDARIES(32) = [ &
    boundary_definition('run.validate', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate'), &
    boundary_definition('run.validate.policy', 'AGENT_POLICY_REQUIRED', 'configuration', 'run.validate'), &
    boundary_definition('run.validate.scope', 'AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate'), &
    boundary_definition('run.validate.model', 'AGENT_MODEL_REQUIRED', 'configuration', 'run.validate'), &
    boundary_definition('policy.authorize', 'AGENT_POLICY_FAILED', 'governance', 'policy.authorize'), &
    boundary_definition('tool.authorize', 'AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize'), &
    boundary_definition('approval.decide', 'AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide'), &
    boundary_definition('model.generate', 'AGENT_MODEL_FAILED', 'model', 'model.generate'), &
    boundary_definition('model.invalid-response', 'MODEL_RESPONSE', 'model', 'model.generate'), &
    boundary_definition('model.stream', 'MODEL_STREAM', 'model', 'model.stream'), &
    boundary_definition('model.unsupported', 'MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream'), &
    boundary_definition('tool.resolve', 'TOOL_NOT_FOUND', 'tool', 'tool.resolve'), &
    boundary_definition('tool.validate', 'TOOL_ARGUMENTS_INVALID', 'tool', 'tool.validate'), &
    boundary_definition('tool.invoke', 'TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke'), &
    boundary_definition('tool.result', 'TOOL_RESULT', 'tool', 'tool.result'), &
    boundary_definition('context.prepare', 'AGENT_CONTEXT_BUDGET', 'resource', 'context.prepare'), &
    boundary_definition('subagent.update', 'AGENT_SUBAGENT_UPDATE_UNSUPPORTED', 'lifecycle', 'subagent.update'), &
    boundary_definition('evaluation.grade', 'AGENT_RUBRIC_FAILED', 'governance', 'evaluation.grade'), &
    boundary_definition('middleware.invoke', 'MIDDLEWARE_FAILED', 'internal', 'middleware.invoke'), &
    boundary_definition('hook.invoke', 'HOOK_FAILED', 'internal', 'hook.invoke'), &
    boundary_definition('sink.emit', 'SINK_DELIVERY_FAILED', 'transport', 'sink.emit'), &
    boundary_definition('stream.deliver', 'STREAM_DELIVERY_FAILED', 'transport', 'stream.deliver'), &
    boundary_definition('run.cleanup', 'EXECUTION_CLEANUP_FAILED', 'lifecycle', 'run.cleanup'), &
    boundary_definition('run.execute', 'EXECUTION_INTERNAL', 'internal', 'run.execute'), &
    boundary_definition('checkpoint.decode', 'CHECKPOINT_TYPE_NOT_ALLOWED', 'governance', 'checkpoint.decode'), &
    boundary_definition('checkpoint.store', 'CHECKPOINT_ERROR', 'lifecycle', 'checkpoint.store'), &
    boundary_definition('plugin.validate', 'PLUGIN_INVALID_MANIFEST', 'configuration', 'plugin.validate'), &
    boundary_definition('plugin.transition', 'PLUGIN_INVALID_TRANSITION', 'lifecycle', 'plugin.transition'), &
    boundary_definition('plugin.drain', 'PLUGIN_DRAIN_TIMEOUT', 'lifecycle', 'plugin.drain'), &
    boundary_definition('plugin.release', 'PLUGIN_INFLIGHT_UNDERFLOW', 'internal', 'plugin.release'), &
    boundary_definition('http.read', 'HTTP_BODY_TOO_LARGE', 'resource', 'http.read'), &
    boundary_definition('mcp.call', 'MCP_ERROR', 'transport', 'mcp.call') &
  ]
contains
  logical function candidate_failure_failed(self)
    class(candidate_failure), intent(in) :: self
    candidate_failure_failed = .false.
    if (allocated(self%code)) candidate_failure_failed = len_trim(self%code) > 0
  end function

  subroutine candidate_failure_init(failure)
    type(candidate_failure), intent(out) :: failure
    failure%code = ''
    failure%category = ''
    failure%operation = ''
    failure%cause = ''
    allocate(character(len=1) :: failure%secondary(0))
  end subroutine

  subroutine candidate_failure_add_secondary(failure, code)
    type(candidate_failure), intent(inout) :: failure
    character(*), intent(in) :: code
    character(:), allocatable :: expanded(:)
    integer :: count, width, index
    if (len_trim(code) == 0) return
    if (allocated(failure%code)) then
      if (trim(failure%code) == trim(code)) return
    end if
    count = 0
    width = 1
    if (allocated(failure%secondary)) then
      count = size(failure%secondary)
      if (count > 0) width = maxval(len_trim(failure%secondary))
      do index = 1, count
        if (trim(failure%secondary(index)) == trim(code)) return
      end do
    end if
    width = max(width, len_trim(code))
    if (width < 1) width = 1
    allocate(character(len=width) :: expanded(count + 1))
    do index = 1, count
      expanded(index) = failure%secondary(index)
    end do
    expanded(count + 1) = code
    call move_alloc(expanded, failure%secondary)
  end subroutine

  subroutine set_failure(failure, code, category, operation, cause)
    type(candidate_failure), intent(out) :: failure
    character(*), intent(in) :: code, category, operation, cause
    failure%code = code
    failure%category = category
    failure%operation = operation
    failure%cause = cause
  end subroutine

  function find_boundary(name) result(found)
    character(*), intent(in) :: name
    integer :: found
    integer :: index
    found = 0
    do index = 1, size(BOUNDARIES)
      if (trim(BOUNDARIES(index)%boundary) == trim(name)) then
        found = index
        return
      end if
    end do
  end function

  function find_known(name) result(found)
    character(*), intent(in) :: name
    integer :: found
    integer :: index
    found = 0
    do index = 1, size(KNOWN)
      if (trim(KNOWN(index)%code) == trim(name)) then
        found = index
        return
      end if
    end do
  end function

  integer function operation_count(definition) result(count)
    type(code_definition), intent(in) :: definition
    count = 0
    if (len_trim(definition%op1) > 0) count = count + 1
    if (len_trim(definition%op2) > 0) count = count + 1
    if (len_trim(definition%op3) > 0) count = count + 1
    if (len_trim(definition%op4) > 0) count = count + 1
  end function

  logical function operation_matches(definition, operation) result(matches)
    type(code_definition), intent(in) :: definition
    character(*), intent(in) :: operation
    matches = len_trim(operation) > 0
    if (.not. matches) return
    matches = trim(definition%op1) == trim(operation)
    if (matches) return
    matches = trim(definition%op2) == trim(operation)
    if (matches) return
    matches = trim(definition%op3) == trim(operation)
    if (matches) return
    matches = trim(definition%op4) == trim(operation)
  end function

  logical function candidate_boundary(boundary, failure) result(found)
    character(*), intent(in) :: boundary
    type(candidate_failure), intent(out) :: failure
    integer :: index
    call candidate_failure_init(failure)
    index = find_boundary(boundary)
    found = index > 0
    if (.not. found) return
    call set_failure(failure, trim(BOUNDARIES(index)%code), &
      trim(BOUNDARIES(index)%category), trim(BOUNDARIES(index)%operation), '')
  end function

  logical function candidate_classify(code, boundary, failure) result(classified)
    character(*), intent(in) :: code, boundary
    type(candidate_failure), intent(out) :: failure
    type(code_definition) :: definition
    integer :: index
    call candidate_failure_init(failure)
    classified = .true.
    if (len_trim(code) == 0) return
    index = find_known(code)
    if (index > 0) then
      definition = KNOWN(index)
      select case (operation_count(definition))
      case (1)
        call set_failure(failure, trim(definition%code), trim(definition%category), &
          trim(definition%op1), code)
        return
      case default
        index = find_boundary(boundary)
        if (index > 0) then
          if (operation_matches(definition, trim(BOUNDARIES(index)%operation))) then
            call set_failure(failure, trim(definition%code), trim(definition%category), &
              trim(BOUNDARIES(index)%operation), code)
            return
          end if
        end if
        call set_failure(failure, 'EXECUTION_INTERNAL', 'internal', 'run.execute', code)
        classified = .false.
        return
      end select
    end if
    index = find_boundary(boundary)
    if (index > 0) then
      call set_failure(failure, trim(BOUNDARIES(index)%code), &
        trim(BOUNDARIES(index)%category), trim(BOUNDARIES(index)%operation), code)
      return
    end if
    call set_failure(failure, 'EXECUTION_INTERNAL', 'internal', 'run.execute', code)
    classified = .false.
  end function

  function candidate_projection(failure) result(text)
    type(candidate_failure), intent(in) :: failure
    character(:), allocatable :: text
    character(:), allocatable :: code, category, operation
    code = failure%code
    if (len_trim(code) == 0) code = 'EXECUTION_INTERNAL'
    category = failure%category
    if (len_trim(category) == 0) category = 'internal'
    operation = failure%operation
    if (len_trim(operation) == 0) operation = 'run.execute'
    text = '{"code":"'//trim(code)//'","category":"'//trim(category)// &
      '","operation":"'//trim(operation)//'"}'
  end function
end module
