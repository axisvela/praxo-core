module praxo_correlation_types
  use praxo_types, only: sdk_error
  implicit none
  private
  public :: CORRELATION_SPEC_VERSION, CORRELATION_INVALID, CORRELATION_CONFLICT
  public :: CORRELATION_PROPAGATION_KIND, CORRELATION_PROPAGATION_VERSION
  public :: CORRELATION_MCP_META_KEY, CORRELATION_OWN_RUN_SOURCE
  public :: correlation_set_error, correlation_fail
  public :: correlation_has_control, correlation_trimmed, correlation_whitespace_only
  public :: correlation_source_valid, correlation_ref_type_valid, correlation_id_valid
  public :: correlation_session_valid, correlation_edge_exists, correlation_edge_allows
  public :: correlation_ref_key, correlation_link_key

  character(*), parameter :: CORRELATION_SPEC_VERSION = '0.5.0'
  character(*), parameter :: CORRELATION_INVALID = 'AGENT_CORRELATION_INVALID'
  character(*), parameter :: CORRELATION_CONFLICT = 'AGENT_CORRELATION_CONFLICT'
  character(*), parameter :: CORRELATION_PROPAGATION_KIND = 'praxo/correlation'
  character(*), parameter :: CORRELATION_PROPAGATION_VERSION = '0.5.0'
  character(*), parameter :: CORRELATION_MCP_META_KEY = 'praxo.correlation/0.5.0'
  character(*), parameter :: CORRELATION_OWN_RUN_SOURCE = 'praxo-core'

  character(len=24), parameter :: REF_TYPES(24) = [ &
    character(len=24) :: 'scope', 'correlation', 'session', 'process', 'checkpoint', &
    'run', 'event', 'namespace', 'registryAgent', 'principal', 'instance', &
    'policyEvaluation', 'policyDecision', 'approval', 'grant', 'humanDecision', &
    'effect', 'receipt', 'operation', 'twin', 'assertion', 'snapshot', 'sandbox', &
    'external']
contains
  subroutine correlation_set_error(error, code, message)
    type(sdk_error), intent(out) :: error
    character(*), intent(in) :: code, message
    error%code = code
    error%message = message
    if (allocated(error%secondary)) deallocate(error%secondary)
  end subroutine

  subroutine correlation_fail(error, code, message)
    type(sdk_error), intent(inout) :: error
    character(*), intent(in) :: code, message
    if (.not. error%failed()) then
      error%code = code
      error%message = message
    end if
  end subroutine

  logical function correlation_has_control(value) result(found)
    character(*), intent(in) :: value
    integer :: i, code
    found = .false.
    do i = 1, len(value)
      code = iachar(value(i:i))
      if (code < 32 .or. code == 127) then
        found = .true.
        return
      end if
    end do
  end function

  logical function correlation_trimmed(value) result(ok)
    character(*), intent(in) :: value
    ok = .true.
    if (len(value) == 0) return
    if (value(1:1) == ' ') ok = .false.
    if (value(len(value):len(value)) == ' ') ok = .false.
  end function

  logical function correlation_whitespace_only(value) result(empty)
    character(*), intent(in) :: value
    integer :: i, code
    empty = .true.
    do i = 1, len(value)
      code = iachar(value(i:i))
      if (code == 32 .or. code == 9 .or. code == 10 .or. code == 11 .or. &
          code == 12 .or. code == 13) cycle
      empty = .false.
      return
    end do
  end function

  logical function correlation_source_valid(value) result(ok)
    character(*), intent(in) :: value
    integer :: i, code
    ok = .false.
    if (len(value) < 1 .or. len(value) > 64) return
    do i = 1, len(value)
      code = iachar(value(i:i))
      if (i == 1) then
        if (.not. ((code >= 97 .and. code <= 122) .or. (code >= 48 .and. code <= 57))) return
      else
        if (.not. ((code >= 97 .and. code <= 122) .or. (code >= 48 .and. code <= 57) .or. &
            code == 46 .or. code == 95 .or. code == 45)) return
      end if
    end do
    ok = .true.
  end function

  logical function correlation_ref_type_valid(value) result(ok)
    character(*), intent(in) :: value
    integer :: i, code, j
    ok = .false.
    if (len(value) < 1 .or. len(value) > 64) return
    if (.not. ((iachar(value(1:1)) >= 97 .and. iachar(value(1:1)) <= 122))) return
    do i = 2, len(value)
      code = iachar(value(i:i))
      if (.not. ((code >= 97 .and. code <= 122) .or. (code >= 65 .and. code <= 90) .or. &
          (code >= 48 .and. code <= 57))) return
    end do
    do j = 1, size(REF_TYPES)
      if (trim(REF_TYPES(j)) == value) then
        ok = .true.
        return
      end if
    end do
  end function

  logical function correlation_id_valid(value) result(ok)
    character(*), intent(in) :: value
    integer :: i, code
    ok = .false.
    if (len(value) < 1 .or. len(value) > 128) return
    if (.not. correlation_trimmed(value)) return
    if (correlation_has_control(value)) return
    do i = 1, len(value)
      code = iachar(value(i:i))
      if (.not. ((code >= 65 .and. code <= 90) .or. (code >= 97 .and. code <= 122) .or. &
          (code >= 48 .and. code <= 57) .or. code == 46 .or. code == 95 .or. &
          code == 58 .or. code == 45)) return
    end do
    ok = .true.
  end function

  logical function correlation_session_valid(value) result(ok)
    character(*), intent(in) :: value
    ok = .false.
    if (len(value) < 1 .or. len(value) > 128) return
    if (.not. correlation_trimmed(value)) return
    if (correlation_has_control(value)) return
    ok = .true.
  end function

  logical function correlation_edge_exists(ltype) result(ok)
    character(*), intent(in) :: ltype
    ok = .true.
    select case (ltype)
    case ('triggered-by', 'retry-of', 'resume-of', 'compensates', 'authorized-by', &
        'approved-by', 'human-decided-by', 'evaluated-by', 'observes', 'links-run')
      ok = .true.
    case default
      ok = .false.
    end select
  end function

  logical function correlation_edge_allows(ltype, rtype) result(ok)
    character(*), intent(in) :: ltype, rtype
    ok = .false.
    select case (ltype)
    case ('triggered-by')
      ok = rtype == 'event' .or. rtype == 'operation' .or. rtype == 'process'
    case ('retry-of')
      ok = rtype == 'run' .or. rtype == 'operation'
    case ('resume-of')
      ok = rtype == 'run' .or. rtype == 'checkpoint'
    case ('compensates')
      ok = rtype == 'effect' .or. rtype == 'operation'
    case ('authorized-by')
      ok = rtype == 'policyDecision'
    case ('approved-by')
      ok = rtype == 'approval'
    case ('human-decided-by')
      ok = rtype == 'humanDecision'
    case ('evaluated-by')
      ok = rtype == 'policyEvaluation'
    case ('observes')
      ok = rtype == 'effect' .or. rtype == 'receipt' .or. rtype == 'assertion'
    case ('links-run')
      ok = rtype == 'run'
    end select
  end function

  function correlation_ref_key(source, rtype, rid, version) result(key)
    character(*), intent(in) :: source, rtype, rid, version
    character(:), allocatable :: key
    key = source//achar(31)//rtype//achar(31)//rid//achar(31)//version//achar(31)
  end function

  function correlation_link_key(ltype, ref_key_value) result(key)
    character(*), intent(in) :: ltype, ref_key_value
    character(:), allocatable :: key
    key = ltype//achar(31)//ref_key_value//achar(31)
  end function
end module praxo_correlation_types
