module praxo_agent_hooks
  use praxo_agent_types
  use praxo_types
  implicit none
  private
  public :: agent_run_after
contains
  subroutine agent_run_after(options, count, current, error)
    type(agent_options), intent(in) :: options
    integer, intent(in) :: count
    type(run_result), intent(in) :: current
    type(sdk_error), intent(inout) :: error
    type(sdk_error) :: first_error, hook_error, original
    logical :: first_failure
    integer :: hook_index, item_index
    original = error
    first_error%code = ''
    first_failure = .false.
    do hook_index = 1, count
      if (.not. associated(options%middleware(hook_index)%after_run)) cycle
      hook_error = original
      call options%middleware(hook_index)%after_run(options%middleware(hook_index)%ctx, current, original, hook_error)
      if (.not. hook_error%failed()) cycle
      if (.not. first_failure) then
        first_error = hook_error
        first_failure = .true.
      else
        call sdk_error_attach_secondary(first_error, string_value(hook_error%code))
        if (allocated(hook_error%secondary)) then
          do item_index = 1, size(hook_error%secondary)
            call sdk_error_attach_secondary(first_error, hook_error%secondary(item_index))
          end do
        end if
      end if
    end do
    if (.not. first_failure) return
    if (.not. original%failed()) then
      error = first_error
    else
      call sdk_error_attach_secondary(error, string_value(first_error%code))
      if (allocated(first_error%secondary)) then
        do item_index = 1, size(first_error%secondary)
          call sdk_error_attach_secondary(error, first_error%secondary(item_index))
        end do
      end if
    end if
  end subroutine
end module
