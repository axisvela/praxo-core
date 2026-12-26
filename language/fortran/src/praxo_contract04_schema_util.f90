module praxo_contract04_schema_util
  use iso_fortran_env, only: int64
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_add_diagnostic
  use praxo_contract04_json, only: C04_MAX_PORTABLE_INT, contract04_json_int
  implicit none
  private
  public :: schema_add, is_nonempty_string, is_semver, segment_ok, versioned_id
  public :: http_url, env_name, requirement_id, unique_nonempty_strings, check_keys
  public :: in_list, valid_portable_int, count_match
contains
  subroutine schema_add(diags, path)
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    character(*), intent(in) :: path
    call contract04_add_diagnostic(diags, 'schema', 'CONFIG_SCHEMA_INVALID', path, &
      'schema constraint failed')
  end subroutine

  logical function is_nonempty_string(doc, node) result(ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    ok = node > 0 .and. json_kind(doc, node) == 'S' .and. len(json_text(doc, node)) > 0
  end function

  logical function is_semver(text) result(ok)
    character(*), intent(in) :: text
    integer :: i, parts, digits
    ok = .false.
    if (len(text) == 0) return
    parts = 1
    digits = 0
    do i = 1, len(text)
      if (text(i:i) == '.') then
        if (digits == 0) return
        parts = parts + 1
        digits = 0
      else if (text(i:i) >= '0' .and. text(i:i) <= '9') then
        digits = digits + 1
      else
        return
      end if
    end do
    ok = parts == 3 .and. digits > 0
  end function

  logical function segment_ok(part, first_lower) result(ok)
    character(*), intent(in) :: part
    logical, intent(in) :: first_lower
    integer :: i, byte
    ok = .false.
    if (len(part) == 0) return
    byte = iachar(part(1:1))
    if (first_lower) then
      if (.not. ((byte >= 97 .and. byte <= 122) .or. &
          (byte >= 48 .and. byte <= 57))) return
    else
      if (.not. (byte >= 97 .and. byte <= 122)) return
    end if
    do i = 1, len(part)
      byte = iachar(part(i:i))
      if (.not. ((byte >= 97 .and. byte <= 122) .or. &
          (byte >= 48 .and. byte <= 57) .or. byte == 45)) return
    end do
    ok = .true.
  end function

  logical function versioned_id(text, extension_id) result(ok)
    character(*), intent(in) :: text
    logical, intent(in) :: extension_id
    character(:), allocatable :: part
    integer :: start, i, parts, dots, last_dot
    logical :: first
    ok = .false.
    dots = 0
    do i = 1, len(text)
      if (text(i:i) == '.') dots = dots + 1
    end do
    parts = dots + 1
    if (extension_id) then
      if (parts < 3) return
    else
      if (parts < 2) return
    end if
    start = 1
    last_dot = 0
    do i = 1, len(text)
      if (text(i:i) == '.') last_dot = i
    end do
    if (last_dot < 1) return
    part = text(last_dot + 1:)
    if (len(part) < 2 .or. part(1:1) /= 'v') return
    do i = 2, len(part)
      if (part(i:i) < '0' .or. part(i:i) > '9') return
    end do
    parts = 0
    do i = 1, last_dot
      if (i == last_dot .or. text(i:i) == '.') then
        part = text(start:i - 1)
        first = parts == 0
        if (.not. segment_ok(part, .not. first)) return
        parts = parts + 1
        start = i + 1
      end if
    end do
    ok = .true.
  end function

  logical function http_url(text) result(ok)
    character(*), intent(in) :: text
    integer :: i, start, host_end, byte
    ok = .false.
    if (len(text) < 8) return
    if (text(1:7) == 'http://') then
      start = 8
    else if (text(1:8) == 'https://') then
      start = 9
    else
      return
    end if
    if (start > len(text)) return
    do i = 1, len(text)
      byte = iachar(text(i:i))
      if (byte <= 32 .or. byte == 127) return
    end do
    host_end = len(text)
    do i = start, len(text)
      if (text(i:i) == '/' .or. text(i:i) == '?' .or. text(i:i) == '#') then
        host_end = i - 1
        exit
      end if
    end do
    ok = host_end >= start
  end function

  logical function env_name(text) result(ok)
    character(*), intent(in) :: text
    integer :: i, byte
    ok = .false.
    if (len(text) == 0) return
    byte = iachar(text(1:1))
    if (.not. ((byte >= 65 .and. byte <= 90) .or. (byte >= 97 .and. byte <= 122) .or. &
        byte == 95)) return
    do i = 1, len(text)
      byte = iachar(text(i:i))
      if (.not. ((byte >= 65 .and. byte <= 90) .or. (byte >= 97 .and. byte <= 122) .or. &
          (byte >= 48 .and. byte <= 57) .or. byte == 95)) return
    end do
    ok = .true.
  end function

  logical function requirement_id(text) result(ok)
    character(*), intent(in) :: text
    integer :: i, byte
    ok = .false.
    if (len(text) == 0) return
    byte = iachar(text(1:1))
    if (.not. ((byte >= 97 .and. byte <= 122) .or. (byte >= 48 .and. byte <= 57))) return
    do i = 1, len(text)
      byte = iachar(text(i:i))
      if (.not. ((byte >= 97 .and. byte <= 122) .or. (byte >= 48 .and. byte <= 57) .or. &
          byte == 46 .or. byte == 45)) return
    end do
    ok = .true.
  end function

  logical function unique_nonempty_strings(doc, node) result(ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    integer, allocatable :: children(:)
    integer :: i, j
    ok = .false.
    if (node <= 0) return
    if (json_kind(doc, node) /= 'A') return
    children = json_children(doc, node)
    if (size(children) == 0) return
    do i = 1, size(children)
      if (.not. is_nonempty_string(doc, children(i))) return
      do j = 1, i - 1
        if (json_text(doc, children(i)) == json_text(doc, children(j))) return
      end do
    end do
    ok = .true.
  end function

  subroutine check_keys(doc, node, allowed, required, path, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: allowed(:), required(:), path
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer, allocatable :: children(:)
    integer :: i, j
    logical :: found
    do i = 1, size(required)
      if (len_trim(required(i)) == 0) cycle
      if (json_get(doc, node, trim(required(i))) == 0) then
        call schema_add(diags, path//'.'//trim(required(i)))
      end if
    end do
    children = json_children(doc, node)
    do i = 1, size(children)
      found = .false.
      do j = 1, size(allowed)
        if (doc%nodes(children(i))%name == allowed(j)) then
          found = .true.
          exit
        end if
      end do
      if (.not. found) call schema_add(diags, path//'.'//doc%nodes(children(i))%name)
    end do
  end subroutine

  logical function in_list(value, choices) result(found)
    character(*), intent(in) :: value, choices(:)
    integer :: i
    found = .false.
    do i = 1, size(choices)
      if (value == choices(i)) then
        found = .true.
        return
      end if
    end do
  end function

  logical function valid_portable_int(doc, node, minimum) result(ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    integer(int64), intent(in) :: minimum
    integer(int64) :: value
    call contract04_json_int(doc, node, minimum, C04_MAX_PORTABLE_INT, value, ok)
  end function

  integer function count_match(doc, children, upto, text) result(count)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: children(:), upto
    character(*), intent(in) :: text
    integer :: i
    count = 0
    do i = 1, upto - 1
      if (json_kind(doc, children(i)) == 'S' .and. json_text(doc, children(i)) == text) count = count + 1
    end do
  end function
end module praxo_contract04_schema_util
