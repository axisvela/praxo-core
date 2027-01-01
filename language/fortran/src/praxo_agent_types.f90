module praxo_agent_types
  use iso_fortran_env, only: int64, real64
  use praxo_types
  use praxo_interfaces
  use praxo_context, only: context_budget
  use praxo_stream, only: stream_part
  use praxo_middleware
  use praxo_lifecycle, only: lifecycle_observer
  implicit none
  private
  public :: agent_before_run_hook, agent_after_run_hook, agent_before_tool_hook
  public :: agent_cancel_hook, agent_stream_hook, agent_interrupt_hook
  public :: agent_parallel_hook, middleware_hook, agent_options
  public :: agent_sync_tool_call, agent_apply_hitl_choice

  abstract interface
    subroutine agent_before_run_hook(ctx, run_id, prompt, error)
      import :: sdk_error
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: run_id, prompt
      type(sdk_error), intent(inout) :: error
    end subroutine
    subroutine agent_after_run_hook(ctx, result, error, hook_error)
      import :: sdk_error, run_result
      class(*), pointer, intent(in) :: ctx
      type(run_result), intent(in) :: result
      type(sdk_error), intent(in) :: error
      type(sdk_error), intent(inout) :: hook_error
    end subroutine
    subroutine agent_before_tool_hook(ctx, name, arguments, error)
      import :: sdk_error
      class(*), pointer, intent(in) :: ctx
      character(:), allocatable, intent(inout) :: name, arguments
      type(sdk_error), intent(inout) :: error
    end subroutine

    logical function agent_cancel_hook(ctx)
      class(*), pointer, intent(in) :: ctx
    end function
    subroutine agent_stream_hook(ctx, part, error)
      import :: sdk_error, stream_part
      class(*), pointer, intent(in) :: ctx
      type(stream_part), intent(in) :: part
      type(sdk_error), intent(inout) :: error
    end subroutine
    subroutine agent_interrupt_hook(ctx, name, arguments, decision_action, &
        new_arguments, response, error)
      import :: sdk_error
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: name, arguments
      character(:), allocatable, intent(out) :: decision_action, new_arguments, response
      type(sdk_error), intent(inout) :: error
    end subroutine

    subroutine agent_parallel_hook(ctx, calls, max_parallel, results, error)
      import :: sdk_error, tool_call, tool_batch_result
      class(*), pointer, intent(in) :: ctx
      type(tool_call), intent(in) :: calls(:)
      integer, intent(in) :: max_parallel
      type(tool_batch_result), allocatable, intent(out) :: results(:)
      type(sdk_error), intent(inout) :: error
    end subroutine
  end interface

  type :: middleware_hook
    procedure(agent_before_run_hook), pointer, nopass :: before_run => null()
    procedure(agent_after_run_hook), pointer, nopass :: after_run => null()
    procedure(agent_before_tool_hook), pointer, nopass :: before_tool => null()
    class(*), pointer :: ctx => null()
  end type

  type :: agent_options
    procedure(lifecycle_observer), pointer, nopass :: observe_lifecycle => null()
    class(*), pointer :: lifecycle_ctx => null()
    class(model), pointer :: provider => null()
    type(registry), pointer :: tools => null()
    class(event_sink), pointer :: events => null()
    class(policy), pointer :: gate => null()
    character(:), allocatable :: system_prompt
    integer :: max_steps = 8
    integer(int64) :: max_tokens = 0
    type(context_budget) :: context
    type(call_limit), pointer :: limits => null()
    type(tool_selection), pointer :: selection => null()
    logical :: redact_emails = .false.
    logical :: redact_pii = .false.
    type(middleware_hook), allocatable :: middleware(:)
    character(:), allocatable :: allowed_tools(:)
    logical :: require_policy = .false.
    logical :: require_tool_scope = .false.
    procedure(agent_cancel_hook), pointer, nopass :: cancelled => null()
    class(*), pointer :: cancel_ctx => null()
    procedure(agent_stream_hook), pointer, nopass :: on_stream => null()
    class(*), pointer :: stream_ctx => null()
    type(delta_handler) :: delta
    procedure(agent_parallel_hook), pointer, nopass :: parallel => null()
    class(*), pointer :: parallel_ctx => null()
    integer :: max_parallel_tools = 1
    character(:), allocatable :: interrupt_on(:)
    procedure(agent_interrupt_hook), pointer, nopass :: on_interrupt => null()
    class(*), pointer :: interrupt_ctx => null()
    real(real64) :: deadline = -1.0_real64
    class(outcome_ledger), pointer :: outcome_ledger => null()
  end type
  contains
    subroutine agent_sync_tool_call(messages, index, item)
      type(message), allocatable, intent(inout) :: messages(:)
      integer, intent(in) :: index
      type(tool_call), intent(in) :: item
      if (.not. allocated(messages)) return
      if (size(messages) < 1) return
      if (.not. allocated(messages(size(messages))%tool_calls)) return
      if (index < 1 .or. index > size(messages(size(messages))%tool_calls)) return
      messages(size(messages))%tool_calls(index)%name = item%name
      messages(size(messages))%tool_calls(index)%arguments = item%arguments
    end subroutine

    subroutine agent_apply_hitl_choice(decision_action, item, approved_name, &
        approved_arguments, new_arguments, skip, error)
      character(*), intent(in) :: decision_action, approved_name, approved_arguments
      type(tool_call), intent(inout) :: item
      character(:), allocatable, intent(in) :: new_arguments
      logical, intent(inout) :: skip
      type(sdk_error), intent(inout) :: error
      select case (trim(decision_action))
        case ('approve')
          if (item%name /= approved_name .or. &
              string_value(item%arguments) /= approved_arguments) then
            error%code = 'AGENT_APPROVAL_DENIED'
            error%message = 'arguments changed after approval'
          end if
        case ('edit')
          if (.not. allocated(new_arguments)) then
            error%code = 'AGENT_INTERRUPT_DECISION_INVALID'
          else
            item%arguments = new_arguments
          end if
        case ('reject')
          error%code = 'AGENT_APPROVAL_DENIED'
          error%message = 'denied by approval'
        case ('respond')
          skip = .true.
        case default
          error%code = 'AGENT_INTERRUPT_DECISION_INVALID'
      end select
    end subroutine
end module praxo_agent_types
