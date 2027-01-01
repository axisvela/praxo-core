module praxo_correlation_observation
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_snapshot_util, only: corr_absent_json
  implicit none
  private
  public :: correlation_validate_traceparent, correlation_format_traceparent
  public :: correlation_validate_tracestate, correlation_encode_observation
  public :: correlation_decode_observation
  integer, parameter :: MAX_TRACESTATE_BYTES = 512
  integer, parameter :: MAX_TRACESTATE_MEMBERS = 32
contains
  logical function lower_hex(char_value) result(ok)
    character, intent(in) :: char_value
    integer :: code
    code = iachar(char_value)
    ok = (code >= 48 .and. code <= 57) .or. (code >= 97 .and. code <= 102)
  end function

  logical function zero_hex(value) result(zeros)
    character(*), intent(in) :: value
    integer :: i
    zeros = .true.
    do i = 1, len(value)
      if (value(i:i) /= '0') then
        zeros = .false.
        return
      end if
    end do
  end function

  subroutine parse_traceparent_text(value, trace_id, span_id, flags, sampled, error)
    character(*), intent(in) :: value
    character(:), allocatable, intent(out) :: trace_id, span_id, flags
    logical, intent(out) :: sampled
    type(sdk_error), intent(inout) :: error
    integer :: i
    trace_id = ''
    span_id = ''
    flags = ''
    sampled = .false.
    if (len(value) > 55 .or. len(value) /= 55) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'traceparent must be a string of at most 55 characters')
      return
    end if
    if (value(1:3) /= '00-' .or. value(36:36) /= '-' .or. value(53:53) /= '-') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'traceparent must be strict lowercase version 00')
      return
    end if
    do i = 4, 35
      if (.not. lower_hex(value(i:i))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'traceparent must be strict lowercase version 00')
        return
      end if
    end do
    do i = 37, 52
      if (.not. lower_hex(value(i:i))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'traceparent must be strict lowercase version 00')
        return
      end if
    end do
    do i = 54, 55
      if (.not. lower_hex(value(i:i))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'traceparent must be strict lowercase version 00')
        return
      end if
    end do
    trace_id = value(4:35)
    span_id = value(37:52)
    flags = value(54:55)
    if (zero_hex(trace_id)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'traceparent trace-id must not be all zero')
      return
    end if
    if (zero_hex(span_id)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'traceparent parent-id must not be all zero')
      return
    end if
    sampled = flag_sampled(flags)
  end subroutine

  logical function flag_sampled(flags) result(sampled)
    character(*), intent(in) :: flags
    integer :: value, i, digit, code
    value = 0
    do i = 1, 2
      code = iachar(flags(i:i))
      if (code >= 48 .and. code <= 57) then
        digit = code - 48
      else
        digit = code - 87
      end if
      value = value * 16 + digit
    end do
    sampled = mod(value, 2) == 1
  end function

  subroutine correlation_validate_traceparent(value_json, result_json, error)
    character(*), intent(in) :: value_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: trace_id, span_id, flags, out
    logical :: sampled, ok
    result_json = ''
    call corr_parse_value(value_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'traceparent must be a string of at most 55 characters')
      return
    end if
    call parse_traceparent_text(json_text(doc, 1), trace_id, span_id, flags, sampled, error)
    if (error%failed()) return
    out = '{"version":"00","traceId":'//corr_quote(trace_id)//',"spanId":'// &
      corr_quote(span_id)//',"flags":'//corr_quote(flags)//',"sampled":'
    if (sampled) then
      out = out//'true}'
    else
      out = out//'false}'
    end if
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'traceparent serialization failed')
  end subroutine

  logical function valid_lower_hex_fixed(value, length_expected) result(ok)
    character(*), intent(in) :: value
    integer, intent(in) :: length_expected
    integer :: i
    ok = len(value) == length_expected
    if (.not. ok) return
    do i = 1, len(value)
      if (.not. lower_hex(value(i:i))) then
        ok = .false.
        return
      end if
    end do
  end function

  subroutine correlation_format_traceparent(trace_id_json, span_id_json, flags_json, &
      result_json, error)
    character(*), intent(in) :: trace_id_json, span_id_json, flags_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: trace_id, span_id, flags, value, t2, s2, f2
    logical :: ok, sampled
    result_json = ''
    call corr_required_string(trace_id_json, trace_id, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'trace-id must be 32 lowercase hex characters')
      return
    end if
    if (.not. valid_lower_hex_fixed(trace_id, 32)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'trace-id must be 32 lowercase hex characters')
      return
    end if
    if (zero_hex(trace_id)) then
      call correlation_fail(error, CORRELATION_INVALID, 'trace-id must not be all zero')
      return
    end if
    call corr_required_string(span_id_json, span_id, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'span-id must be 16 lowercase hex characters')
      return
    end if
    if (.not. valid_lower_hex_fixed(span_id, 16)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'span-id must be 16 lowercase hex characters')
      return
    end if
    if (zero_hex(span_id)) then
      call correlation_fail(error, CORRELATION_INVALID, 'span-id must not be all zero')
      return
    end if
    call corr_required_string(flags_json, flags, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'trace flags must be 2 lowercase hex characters')
      return
    end if
    if (.not. valid_lower_hex_fixed(flags, 2)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'trace flags must be 2 lowercase hex characters')
      return
    end if
    value = '00-'//trace_id//'-'//span_id//'-'//flags
    call parse_traceparent_text(value, t2, s2, f2, sampled, error)
    if (error%failed()) return
    result_json = corr_quote(value)
    if (.false.) t2 = ''
  end subroutine

  logical function tracestate_key_valid(key) result(ok)
    character(*), intent(in) :: key
    integer :: at_pos, i, code
    character :: ch
    ok = .false.
    if (len(key) < 1) return
    at_pos = index(key, '@')
    if (at_pos == 0) then
      if (len(key) > 256) return
      code = iachar(key(1:1))
      if (.not. (code >= 97 .and. code <= 122)) return
      do i = 2, len(key)
        code = iachar(key(i:i))
        if (.not. ((code >= 97 .and. code <= 122) .or. (code >= 48 .and. code <= 57) .or. &
            code == 95 .or. code == 42 .or. code == 47 .or. code == 58 .or. &
            code == 45)) return
      end do
      ok = .true.
    else
      if (at_pos == 1 .or. at_pos == len(key)) return
      code = iachar(key(1:1))
      if (.not. ((code >= 97 .and. code <= 122) .or. (code >= 48 .and. code <= 57))) return
      do i = 2, at_pos - 1
        code = iachar(key(i:i))
        if (.not. ((code >= 97 .and. code <= 122) .or. (code >= 48 .and. code <= 57) .or. &
            code == 95 .or. code == 45)) return
      end do
      code = iachar(key(at_pos + 1:at_pos + 1))
      if (.not. (code >= 97 .and. code <= 122)) return
      if (len(key) - at_pos > 256) return
      do i = at_pos + 2, len(key)
        code = iachar(key(i:i))
        if (.not. ((code >= 97 .and. code <= 122) .or. (code >= 48 .and. code <= 57) .or. &
            code == 95 .or. code == 42 .or. code == 45)) return
      end do
      if (.false.) ch = ' '
      ok = .true.
    end if
  end function

  logical function tracestate_value_valid(value) result(ok)
    character(*), intent(in) :: value
    integer :: i, code
    ok = .false.
    if (len(value) < 1) return
    if (value(1:1) == ' ' .or. value(len(value):len(value)) == ' ') return
    do i = 1, len(value)
      code = iachar(value(i:i))
      if (code < 32 .or. code > 126) return
      if (code == 44 .or. code == 61) return
    end do
    ok = .true.
  end function

  subroutine parse_tracestate_text(value, parsed_json, error)
    character(*), intent(in) :: value
    character(:), allocatable, intent(out) :: parsed_json
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: keys(:), text, key, val, out
    character(len=1024) :: member
    integer :: i, start_pos, length_member, eq_pos, n, j
    logical :: duplicate, ok
    parsed_json = ''
    out = '['
    allocate(character(len=256) :: keys(0))
    n = 0
    start_pos = 1
    do
      if (start_pos > len(value) + 1) exit
      length_member = 0
      do i = start_pos, len(value)
        if (value(i:i) == ',') exit
        length_member = length_member + 1
      end do
      if (length_member >= len(member)) then
        call correlation_fail(error, CORRELATION_INVALID, 'tracestate key invalid')
        return
      end if
      member = ''
      if (length_member > 0) member(1:length_member) = &
        value(start_pos:start_pos + length_member - 1)
      start_pos = start_pos + length_member + 1
      n = n + 1
      if (n > MAX_TRACESTATE_MEMBERS) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'tracestate exceeds member limit')
        return
      end if
      text = trim(member(1:length_member))
      do while (len(text) > 0)
        if (text(1:1) == ' ') then
          text = text(2:)
        else
          exit
        end if
      end do
      do while (len(text) > 0)
        if (text(len(text):len(text)) == ' ') then
          text = text(:len(text) - 1)
        else
          exit
        end if
      end do
      eq_pos = index(text, '=')
      if (eq_pos == 0) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'tracestate member missing')
        return
      end if
      key = text(:eq_pos - 1)
      val = text(eq_pos + 1:)
      if (.not. tracestate_key_valid(key)) then
        call correlation_fail(error, CORRELATION_INVALID, 'tracestate key invalid')
        return
      end if
      duplicate = .false.
      do j = 1, size(keys)
        if (keys(j) == key) then
          duplicate = .true.
          exit
        end if
      end do
      if (duplicate) then
        call correlation_fail(error, CORRELATION_INVALID, 'duplicate tracestate key')
        return
      end if
      if (.not. tracestate_value_valid(val)) then
        call correlation_fail(error, CORRELATION_INVALID, 'tracestate value invalid')
        return
      end if
      call append_key(keys, key)
      if (n > 1) out = out//','
      out = out//'{"key":'//corr_quote(key)//',"value":'//corr_quote(val)//'}'
      if (start_pos > len(value)) exit
    end do
    out = out//']'
    parsed_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'tracestate serialization failed')
  end subroutine

  subroutine append_key(items, value)
    character(:), allocatable, intent(inout) :: items(:)
    character(*), intent(in) :: value
    character(:), allocatable :: expanded(:)
    integer :: n
    n = size(items)
    allocate(character(len=256) :: expanded(n + 1))
    if (n > 0) expanded(:n) = items
    expanded(n + 1) = value
    call move_alloc(expanded, items)
  end subroutine

  subroutine correlation_validate_tracestate(value_json, result_json, error)
    character(*), intent(in) :: value_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: value
    result_json = ''
    call corr_parse_value(value_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) == 'Z') then
      result_json = '[]'
      return
    end if
    if (json_kind(doc, 1) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'tracestate must be a string')
      return
    end if
    value = json_text(doc, 1)
    if (correlation_has_control(value)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'tracestate contains control characters')
      return
    end if
    if (len(value) > MAX_TRACESTATE_BYTES) then
      call correlation_fail(error, CORRELATION_INVALID, 'tracestate exceeds byte limit')
      return
    end if
    if (correlation_whitespace_only(value)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'tracestate must not be empty when present')
      return
    end if
    call parse_tracestate_text(value, result_json, error)
  end subroutine

  function normalize_tracestate(parsed_json) result(normalized)
    character(*), intent(in) :: parsed_json
    character(:), allocatable :: normalized
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: i, k_node, v_node
    logical :: ok
    normalized = ''
    ok = corr_parse(parsed_json, doc)
    if (.not. ok) return
    children = json_children(doc, 1)
    do i = 1, size(children)
      k_node = corr_field(doc, children(i), 'key')
      v_node = corr_field(doc, children(i), 'value')
      if (i > 1) normalized = normalized//','
      normalized = normalized//json_text(doc, k_node)//'='//json_text(doc, v_node)
    end do
  end function

  subroutine correlation_encode_observation(trace_id_json, span_id_json, flags_json, &
      tracestate_json, traceparent_json, result_json, error)
    character(*), intent(in) :: trace_id_json, span_id_json, flags_json
    character(*), intent(in) :: tracestate_json, traceparent_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: trace_id, span_id, flags, traceparent, out
    character(:), allocatable :: parsed_trace, state_json, normalized
    type(json_document) :: doc
    logical :: ok, sampled, trace_id_absent, span_id_absent, traceparent_absent
    result_json = ''
    trace_id_absent = corr_absent_json(trace_id_json)
    span_id_absent = corr_absent_json(span_id_json)
    traceparent_absent = corr_absent_json(traceparent_json)
    if (.not. traceparent_absent) then
      if (.not. trace_id_absent .or. .not. span_id_absent) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'provide traceparent or trace_id/span_id, not both')
        return
      end if
      call corr_parse_value(traceparent_json, doc, error)
      if (error%failed()) return
      if (json_kind(doc, 1) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'traceparent must be a string of at most 55 characters')
        return
      end if
      call parse_traceparent_text(json_text(doc, 1), trace_id, span_id, flags, &
        sampled, error)
      if (error%failed()) return
    else
      call corr_required_string(trace_id_json, trace_id, ok)
      if (.not. ok) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'trace-id must be 32 lowercase hex characters')
        return
      end if
      call corr_required_string(span_id_json, span_id, ok)
      if (.not. ok) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'span-id must be 16 lowercase hex characters')
        return
      end if
      call corr_required_string(flags_json, flags, ok)
      if (.not. ok) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'trace flags must be 2 lowercase hex characters')
        return
      end if
    end if
    call correlation_format_traceparent(corr_quote(trace_id), corr_quote(span_id), &
      corr_quote(flags), parsed_trace, error)
    if (error%failed()) return
    traceparent = trace_id
    call corr_parse_value(parsed_trace, doc, error)
    if (error%failed()) return
    traceparent = json_text(doc, 1)
    out = '{"traceparent":'//corr_quote(traceparent)
    if (.not. corr_absent_json(tracestate_json)) then
      call correlation_validate_tracestate(tracestate_json, state_json, error)
      if (error%failed()) return
      normalized = normalize_tracestate(state_json)
      if (len(normalized) > 0) then
        out = out//',"tracestate":'//corr_quote(normalized)
      end if
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'observation serialization failed')
  end subroutine

  subroutine lowercase_ascii(value, lowered)
    character(*), intent(in) :: value
    character(:), allocatable, intent(out) :: lowered
    integer :: i, code
    lowered = value
    do i = 1, len(lowered)
      code = iachar(lowered(i:i))
      if (code >= 65 .and. code <= 90) lowered(i:i) = achar(code + 32)
    end do
  end subroutine

  subroutine correlation_decode_observation(headers_json, result_json, error)
    character(*), intent(in) :: headers_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: i, node
    character(:), allocatable :: key, lowered, value, traceparent, tracestate_raw
    character(:), allocatable :: trace_id, span_id, flags, state_json, normalized, out
    logical :: has_traceparent, has_tracestate, sampled, ok
    result_json = ''
    call corr_parse_value(headers_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'headers must be an object')
      return
    end if
    has_traceparent = .false.
    has_tracestate = .false.
    traceparent = ''
    tracestate_raw = ''
    children = json_children(doc, 1)
    do i = 1, size(children)
      node = children(i)
      key = doc%nodes(node)%name
      if (json_kind(doc, node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'header names and values must be strings')
        return
      end if
      value = json_text(doc, node)
      if (correlation_has_control(value)) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'header value contains control characters')
        return
      end if
      call lowercase_ascii(key, lowered)
      if (same_string(lowered, 'traceparent')) then
        has_traceparent = .true.
        traceparent = value
      else if (same_string(lowered, 'tracestate')) then
        has_tracestate = .true.
        tracestate_raw = value
      end if
    end do
    if (.not. has_traceparent) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'traceparent header is required')
      return
    end if
    call parse_traceparent_text(traceparent, trace_id, span_id, flags, sampled, error)
    if (error%failed()) return
    normalized = ''
    if (has_tracestate) then
      call parse_tracestate_text(tracestate_raw, state_json, error)
      if (error%failed()) return
      normalized = normalize_tracestate(state_json)
    end if
    out = '{"traceId":'//corr_quote(trace_id)//',"spanId":'//corr_quote(span_id)// &
      ',"flags":'//corr_quote(flags)//',"sampled":'
    if (sampled) then
      out = out//'true'
    else
      out = out//'false'
    end if
    if (len(normalized) > 0) then
      out = out//',"tracestate":'//corr_quote(normalized)
    else
      out = out//',"tracestate":null'
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'observation serialization failed')
  end subroutine
end module praxo_correlation_observation
