module praxo_otel_w3c
  implicit none
  private
  public :: otel_trace_context, otel_extract, otel_inject, otel_tracestate_valid
  type :: otel_trace_context
    character(32) :: trace_id = ''
    character(16) :: span_id = ''
    character(2) :: flags = '01'
    character(512) :: tracestate = ''
  end type
contains
  logical function lower_hex(text)
    character(*), intent(in) :: text
    integer :: i
    lower_hex = .false.
    do i = 1, len(text)
      if (index('0123456789abcdef',text(i:i)) == 0) return
    end do
    lower_hex = .true.
  end function

  subroutine otel_extract(traceparent, tracestate, context, valid)
    character(*), intent(in) :: traceparent, tracestate
    type(otel_trace_context), intent(out) :: context
    logical, intent(out) :: valid
    valid = .false.
    if (len(traceparent) /= 55) return
    if (traceparent(1:3) /= '00-' .or. traceparent(36:36) /= '-' .or. traceparent(53:53) /= '-') return
    if (.not. lower_hex(traceparent(4:35)) .or. .not. lower_hex(traceparent(37:52)) .or. &
        .not. lower_hex(traceparent(54:55))) return
    if (traceparent(4:35) == repeat('0',32) .or. traceparent(37:52) == repeat('0',16)) return
    if (.not. otel_tracestate_valid(tracestate)) return
    context%trace_id = traceparent(4:35)
    context%span_id = traceparent(37:52)
    context%flags = traceparent(54:55)
    context%tracestate = tracestate
    valid = .true.
  end subroutine

  function otel_inject(context) result(traceparent)
    type(otel_trace_context), intent(in) :: context
    character(:), allocatable :: traceparent
    type(otel_trace_context) :: checked
    logical :: valid
    traceparent = '00-'//context%trace_id//'-'//context%span_id//'-'//context%flags
    call otel_extract(traceparent, trim(context%tracestate), checked, valid)
    if (.not. valid) traceparent = ''
  end function

  logical function key_chars(text, first_digit)
    character(*), intent(in) :: text
    logical, intent(in) :: first_digit
    integer :: i
    key_chars = .false.
    if (len(text) < 1) return
    if (index('abcdefghijklmnopqrstuvwxyz',text(1:1)) == 0) then
      if (.not. first_digit .or. index('0123456789',text(1:1)) == 0) return
    end if
    do i = 2, len(text)
      if (index('abcdefghijklmnopqrstuvwxyz0123456789_-*/',text(i:i)) == 0) return
    end do
    key_chars = .true.
  end function

  logical function otel_tracestate_valid(text) result(valid)
    character(*), intent(in) :: text
    character(256) :: keys(32)
    character(:), allocatable :: member, key, value
    integer :: start, last, equal, count, i, at
    valid = .false.
    if (len(text) > 512) return
    if (len(text) == 0) then
      valid = .true.
      return
    end if
    start = 1; count = 0
    do
      last = index(text(start:), ',')
      if (last == 0) then
        member = text(start:)
      else
        member = text(start:start+last-2)
      end if
      member = trim(adjustl(member))
      equal = index(member, '=')
      if (equal < 2 .or. equal == len(member)) return
      key = member(:equal-1); value = member(equal+1:)
      if (len(key) > 256 .or. len(value) > 256) return
      at = index(key, '@')
      if (at == 0) then
        if (.not. key_chars(key,.false.)) return
      else
        if (at < 2 .or. at > 242 .or. len(key)-at > 14) return
        if (.not. key_chars(key(:at-1),.true.) .or. .not. key_chars(key(at+1:),.false.)) return
      end if
      do i = 1, len(value)
        if (iachar(value(i:i)) < 32 .or. iachar(value(i:i)) > 126) return
        if (value(i:i) == '=' .or. value(i:i) == ',') return
      end do
      if (value(len(value):) == ' ') return
      count = count + 1
      if (count > 32) return
      if (any(keys(:count-1) == key)) return
      keys(count) = key
      if (last == 0) exit
      start = start + last
      if (start > len(text)) return
    end do
    valid = .true.
  end function
end module
