module praxo_contract04_json_parse
  use iso_fortran_env, only: int64
  use ieee_arithmetic, only: ieee_is_finite
  use praxo_types, only: sdk_error
  use praxo_unicode, only: valid_utf8, decode_json_string, quote_json
  use praxo_json, only: json_document, json_node, json_get, json_children
  use praxo_json, only: json_kind, json_text
  implicit none
  private
  public :: C04_API_VERSION, C04_SPEC_VERSION, C04_MAX_INPUT, C04_MAX_PORTABLE_INT
  public :: contract04_parse_any, contract04_parse_document
  public :: contract04_read_file, contract04_promote_version, contract04_json_quote

  character(*), parameter :: C04_API_VERSION = 'praxo.config/v1'
  character(*), parameter :: C04_SPEC_VERSION = '0.4.0'
  integer, parameter :: C04_MAX_INPUT = 1048576
  integer(int64), parameter :: C04_MAX_PORTABLE_INT = 2147483647_int64
  integer, parameter :: C04_MAX_DEPTH = 128
  integer(int64), parameter :: C04_MAX_EXACT_INT = 9007199254740991_int64
contains
  subroutine contract04_parse_any(text, doc, ok, code)
    character(*), intent(in) :: text
    type(json_document), intent(out) :: doc
    logical, intent(out) :: ok
    character(:), allocatable, intent(out) :: code
    type(json_node), allocatable :: nodes(:)
    type(sdk_error) :: decode_error
    integer :: capacity, count, cursor, root
    character(:), allocatable :: failure_code
    ok = .false.
    code = ''
    failure_code = ''
    if (len(text) > C04_MAX_INPUT) then
      code = 'CONFIG_JSON_TOO_LARGE'
      allocate(doc%nodes(0))
      return
    end if
    if (.not. valid_utf8(text)) then
      code = 'CONFIG_JSON_INVALID_UTF8'
      allocate(doc%nodes(0))
      return
    end if
    capacity = 256
    allocate(nodes(capacity))
    count = 0
    cursor = 1
    root = parse_value(0, '', 0)
    if (len(failure_code) == 0) then
      call skip_space()
      if (cursor <= len(text)) failure_code = 'CONFIG_JSON_TRAILING'
    end if
    if (len(failure_code) > 0) then
      code = failure_code
      deallocate(nodes)
      allocate(doc%nodes(0))
      return
    end if
    allocate(doc%nodes(count))
    if (count > 0) doc%nodes(:count) = nodes(:count)
    ok = root > 0
  contains
    subroutine set_failure(value)
      character(*), intent(in) :: value
      if (len(failure_code) == 0) failure_code = value
    end subroutine

    logical function digit_at(position) result(is_digit)
      integer, intent(in) :: position
      integer :: byte
      is_digit = .false.
      if (position < 1 .or. position > len(text)) return
      byte = iachar(text(position:position))
      is_digit = byte >= 48 .and. byte <= 57
    end function

    subroutine skip_space()
      integer :: byte
      do while (cursor <= len(text))
        byte = iachar(text(cursor:cursor))
        if (byte == 32 .or. byte == 9 .or. byte == 10 .or. byte == 13) then
          cursor = cursor + 1
        else
          exit
        end if
      end do
    end subroutine

    integer function add_node(parent, name, kind, value_text) result(index)
      integer, intent(in) :: parent
      character(*), intent(in) :: name, kind, value_text
      type(json_node), allocatable :: expanded(:)
      index = count + 1
      if (index > capacity) then
        allocate(expanded(capacity * 2))
        expanded(:capacity) = nodes(:capacity)
        call move_alloc(expanded, nodes)
        capacity = capacity * 2
      end if
      count = index
      nodes(index)%kind = kind(1:1)
      nodes(index)%parent = parent
      nodes(index)%name = name
      nodes(index)%text = value_text
    end function

    recursive integer function parse_value(parent, name, depth) result(index)
      integer, intent(in) :: parent, depth
      character(*), intent(in) :: name
      character :: byte
      integer :: start_pos
      character(:), allocatable :: key, str, token, number_text
      character(:), allocatable :: child_keys(:)
      integer :: i, value_index
      integer(int64) :: int_value, digit_value
      real(8) :: real_value
      integer :: status
      logical :: is_float, duplicate, negative
      index = 0
      if (len(failure_code) > 0) return
      if (depth > C04_MAX_DEPTH) then
        call set_failure('CONFIG_JSON_INVALID')
        return
      end if
      call skip_space()
      if (cursor > len(text)) then
        call set_failure('CONFIG_JSON_INVALID')
        return
      end if
      byte = text(cursor:cursor)
      select case (byte)
      case ('{')
        index = add_node(parent, name, 'O', '')
        cursor = cursor + 1
        allocate(character(len=1) :: child_keys(0))
        call skip_space()
        if (cursor <= len(text)) then
          if (text(cursor:cursor) == '}') then
            cursor = cursor + 1
            return
          end if
        end if
        do
          call skip_space()
          if (cursor > len(text)) then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          if (text(cursor:cursor) /= '"') then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          call decode_json_string(text, cursor, key, decode_error)
          if (decode_error%failed()) then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          duplicate = .false.
          do i = 1, size(child_keys)
            if (child_keys(i) == key) then
              duplicate = .true.
              exit
            end if
          end do
          if (duplicate) then
            call set_failure('CONFIG_JSON_DUPLICATE_KEY')
            return
          end if
          call append_string(child_keys, key)
          call skip_space()
          if (cursor > len(text)) then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          if (text(cursor:cursor) /= ':') then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          cursor = cursor + 1
          value_index = parse_value(index, key, depth + 1)
          if (len(failure_code) > 0) return
          call skip_space()
          if (cursor > len(text)) then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          if (text(cursor:cursor) == '}') then
            cursor = cursor + 1
            return
          end if
          if (text(cursor:cursor) /= ',') then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          cursor = cursor + 1
        end do
      case ('[')
        index = add_node(parent, name, 'A', '')
        cursor = cursor + 1
        call skip_space()
        if (cursor <= len(text)) then
          if (text(cursor:cursor) == ']') then
            cursor = cursor + 1
            return
          end if
        end if
        do
          value_index = parse_value(index, '', depth + 1)
          if (len(failure_code) > 0) return
          call skip_space()
          if (cursor > len(text)) then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          if (text(cursor:cursor) == ']') then
            cursor = cursor + 1
            return
          end if
          if (text(cursor:cursor) /= ',') then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          cursor = cursor + 1
        end do
      case ('"')
        call decode_json_string(text, cursor, str, decode_error)
        if (decode_error%failed()) then
          call set_failure('CONFIG_JSON_INVALID')
          return
        end if
        index = add_node(parent, name, 'S', str)
      case ('t')
        index = literal_value(parent, name, 'true', 'T')
      case ('f')
        index = literal_value(parent, name, 'false', 'F')
      case ('n')
        index = literal_value(parent, name, 'null', 'Z')
      case default
        if (byte == '-' .or. (iachar(byte) >= 48 .and. iachar(byte) <= 57)) then
          start_pos = cursor
          if (byte == '-') cursor = cursor + 1
          if (cursor > len(text)) then
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          if (text(cursor:cursor) == '0') then
            cursor = cursor + 1
          else if (iachar(text(cursor:cursor)) >= 49 .and. iachar(text(cursor:cursor)) <= 57) then
            cursor = cursor + 1
            do while (digit_at(cursor))
              cursor = cursor + 1
            end do
          else
            call set_failure('CONFIG_JSON_INVALID')
            return
          end if
          is_float = .false.
          if (cursor <= len(text)) then
            if (text(cursor:cursor) == '.') then
              is_float = .true.
              cursor = cursor + 1
              if (.not. digit_at(cursor)) then
                call set_failure('CONFIG_JSON_INVALID')
                return
              end if
              do while (digit_at(cursor))
                cursor = cursor + 1
              end do
            end if
          end if
          if (cursor <= len(text)) then
            if (text(cursor:cursor) == 'e' .or. text(cursor:cursor) == 'E') then
              is_float = .true.
              cursor = cursor + 1
              if (cursor <= len(text)) then
                if (text(cursor:cursor) == '+' .or. text(cursor:cursor) == '-') cursor = cursor + 1
              end if
              if (.not. digit_at(cursor)) then
                call set_failure('CONFIG_JSON_INVALID')
                return
              end if
              do while (digit_at(cursor))
                cursor = cursor + 1
              end do
            end if
          end if
          token = text(start_pos:cursor - 1)
          if (is_float) then
            read(token, *, iostat=status) real_value
            if (status /= 0) then
              call set_failure('CONFIG_JSON_INVALID')
              return
            end if
            if (.not. ieee_is_finite(real_value)) then
              call set_failure('CONFIG_JSON_INVALID')
              return
            end if
          else
            negative = token(1:1) == '-'
            int_value = 0_int64
            i = 1
            if (negative) i = 2
            do while (i <= len(token))
              digit_value = int(iachar(token(i:i)) - 48, int64)
              if (int_value > (C04_MAX_EXACT_INT - digit_value) / 10_int64) then
                call set_failure('CONFIG_JSON_INVALID')
                return
              end if
              int_value = int_value * 10_int64 + digit_value
              i = i + 1
            end do
          end if
          number_text = token
          index = add_node(parent, name, 'N', number_text)
        else
          call set_failure('CONFIG_JSON_INVALID')
        end if
      end select
    end function

    integer function literal_value(parent, name, expected, kind) result(index)
      integer, intent(in) :: parent
      character(*), intent(in) :: name, expected, kind
      if (cursor + len(expected) - 1 > len(text)) then
        call set_failure('CONFIG_JSON_INVALID')
        index = 0
        return
      end if
      if (text(cursor:cursor + len(expected) - 1) /= expected) then
        call set_failure('CONFIG_JSON_INVALID')
        index = 0
        return
      end if
      cursor = cursor + len(expected)
      index = add_node(parent, name, kind, expected)
    end function

    subroutine append_string(items, value)
      character(:), allocatable, intent(inout) :: items(:)
      character(*), intent(in) :: value
      character(:), allocatable :: expanded(:)
      integer :: n
      n = size(items)
      allocate(character(len=len(value)) :: expanded(n + 1))
      if (n > 0) expanded(:n) = items
      expanded(n + 1) = value
      call move_alloc(expanded, items)
    end subroutine
  end subroutine

  subroutine contract04_parse_document(text, doc, ok, code)
    character(*), intent(in) :: text
    type(json_document), intent(out) :: doc
    logical, intent(out) :: ok
    character(:), allocatable, intent(out) :: code
    call contract04_parse_any(text, doc, ok, code)
    if (.not. ok) return
    if (json_kind(doc, 1) /= 'O') then
      ok = .false.
      code = 'CONFIG_JSON_NOT_OBJECT'
      if (allocated(doc%nodes)) deallocate(doc%nodes)
      allocate(doc%nodes(0))
    end if
  end subroutine

  subroutine contract04_read_file(path, content, ok)
    character(*), intent(in) :: path
    character(:), allocatable, intent(out) :: content
    logical, intent(out) :: ok
    integer :: unit, ios
    integer(int64) :: size_bytes
    content = ''
    ok = .false.
    open(newunit=unit, file=path, access='stream', form='unformatted', &
      status='old', action='read', iostat=ios)
    if (ios /= 0) return
    inquire(unit=unit, size=size_bytes)
    if (size_bytes > 0_int64) then
      if (size_bytes > int(huge(0), int64)) then
        close(unit)
        return
      end if
      allocate(character(len=int(size_bytes)) :: content)
      read(unit, pos=1, iostat=ios) content
      if (ios /= 0) then
        content = ''
        close(unit)
        return
      end if
    end if
    close(unit)
    ok = .true.
  end subroutine

  function promote_spaced(raw, old_text, new_text) result(output)
    character(*), intent(in) :: raw, old_text, new_text
    character(:), allocatable :: output
    integer :: position, found
    output = ''
    position = 1
    do
      if (position > len(raw)) exit
      found = index(raw(position:), old_text)
      if (found == 0) then
        output = output//raw(position:)
        exit
      end if
      output = output//raw(position:position + found - 2)//new_text
      position = position + found - 1 + len(old_text)
    end do
  end function

  function contract04_promote_version(raw) result(output)
    character(*), intent(in) :: raw
    character(:), allocatable :: output
    output = promote_spaced(raw, '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
    output = promote_spaced(output, '"contractVersion":"0.3.0"', '"contractVersion":"0.4.0"')
  end function

  function contract04_json_quote(text) result(output)
    character(*), intent(in) :: text
    character(:), allocatable :: output
    type(sdk_error) :: error
    output = quote_json(text, error)
  end function
end module praxo_contract04_json_parse
