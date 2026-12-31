module praxo_correlation_json
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_node, json_get, json_children
  use praxo_json, only: json_kind, json_text, json_equal
  use praxo_contract04_json_parse, only: contract04_parse_any, contract04_json_quote
  use praxo_correlation_types, only: correlation_set_error, CORRELATION_INVALID
  implicit none
  private
  public :: corr_parse, corr_parse_value
  public :: corr_quote, corr_canonical, corr_canonical_text, corr_byte_len
  public :: corr_required_string, corr_optional_string, corr_json_int
  public :: corr_bool, corr_null, corr_field, corr_child_text
contains
  logical function corr_parse(text, doc) result(ok)
    character(*), intent(in) :: text
    type(json_document), intent(out) :: doc
    character(:), allocatable :: code
    call contract04_parse_any(text, doc, ok, code)
  end function

  subroutine corr_parse_value(text, doc, error)
    character(*), intent(in) :: text
    type(json_document), intent(out) :: doc
    type(sdk_error), intent(inout) :: error
    if (error%failed()) return
    if (.not. corr_parse(text, doc)) then
      call correlation_set_error(error, CORRELATION_INVALID, 'invalid JSON value')
    end if
  end subroutine

  function corr_quote(text) result(output)
    character(*), intent(in) :: text
    character(:), allocatable :: output
    output = contract04_json_quote(text)
  end function

  recursive function corr_canonical(doc, node) result(output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable :: output
    character(:), allocatable :: keys(:), item, child_text
    integer, allocatable :: children(:)
    integer :: i, j, n
    if (node < 1 .or. node > size(doc%nodes)) then
      output = 'null'
      return
    end if
    select case (json_kind(doc, node))
    case ('S')
      output = corr_quote(json_text(doc, node))
    case ('N')
      output = json_text(doc, node)
    case ('T')
      output = 'true'
    case ('F')
      output = 'false'
    case ('Z')
      output = 'null'
    case ('A')
      children = json_children(doc, node)
      output = '['
      do i = 1, size(children)
        if (i > 1) output = output//','
        output = output//corr_canonical(doc, children(i))
      end do
      output = output//']'
    case ('O')
      children = json_children(doc, node)
      n = size(children)
      allocate(character(len=max(1, maxval_len(doc, children))) :: keys(n))
      do i = 1, n
        keys(i) = doc%nodes(children(i))%name
      end do
      do i = 1, n - 1
        do j = i + 1, n
          if (keys(j) < keys(i)) then
            item = keys(i)
            keys(i) = keys(j)
            keys(j) = item
          end if
        end do
      end do
      output = '{'
      do i = 1, n
        if (i > 1) output = output//','
        child_text = corr_canonical(doc, json_get(doc, node, trim(keys(i))))
        output = output//corr_quote(trim(keys(i)))//':'//child_text
      end do
      output = output//'}'
    case default
      output = 'null'
    end select
  end function

  integer function maxval_len(doc, children) result(width)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: children(:)
    integer :: i
    width = 0
    do i = 1, size(children)
      width = max(width, len(doc%nodes(children(i))%name))
    end do
  end function

  function corr_canonical_text(text, ok) result(output)
    character(*), intent(in) :: text
    logical, intent(out) :: ok
    character(:), allocatable :: output
    type(json_document) :: doc
    output = ''
    ok = corr_parse(text, doc)
    if (.not. ok) return
    output = corr_canonical(doc, 1)
  end function

  integer function corr_byte_len(text) result(length_bytes)
    character(*), intent(in) :: text
    character(:), allocatable :: canonical
    logical :: ok
    canonical = corr_canonical_text(text, ok)
    if (.not. ok) then
      length_bytes = len(text)
    else
      length_bytes = len(canonical)
    end if
  end function

  subroutine corr_required_string(text, value, ok)
    character(*), intent(in) :: text
    character(:), allocatable, intent(out) :: value
    logical, intent(out) :: ok
    type(json_document) :: doc
    value = ''
    ok = corr_parse(text, doc)
    if (.not. ok) return
    ok = .false.
    if (size(doc%nodes) /= 1) return
    if (json_kind(doc, 1) /= 'S') return
    value = json_text(doc, 1)
    ok = .true.
  end subroutine

  subroutine corr_optional_string(text, present, value, ok)
    character(*), intent(in) :: text
    logical, intent(out) :: present
    character(:), allocatable, intent(out) :: value
    logical, intent(out) :: ok
    type(json_document) :: doc
    present = .false.
    value = ''
    ok = .true.
    if (len_trim(text) == 0) return
    ok = corr_parse(text, doc)
    if (.not. ok) return
    if (size(doc%nodes) /= 1) then
      ok = .false.
      return
    end if
    if (json_kind(doc, 1) == 'Z') return
    if (json_kind(doc, 1) /= 'S') then
      ok = .false.
      return
    end if
    present = .true.
    value = json_text(doc, 1)
  end subroutine

  subroutine corr_json_int(doc, node, value, ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    integer(int64), intent(out) :: value
    logical, intent(out) :: ok
    character(:), allocatable :: text
    integer :: i, status
    value = 0_int64
    ok = .false.
    if (node < 1 .or. node > size(doc%nodes)) return
    if (json_kind(doc, node) /= 'N') return
    text = json_text(doc, node)
    if (len(text) == 0) return
    do i = 1, len(text)
      if (text(i:i) == '.' .or. text(i:i) == 'e' .or. text(i:i) == 'E') return
    end do
    read(text, *, iostat=status) value
    if (status /= 0) return
    ok = .true.
  end subroutine

  subroutine corr_bool(doc, node, value, ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    logical, intent(out) :: value
    logical, intent(out) :: ok
    character :: kind
    value = .false.
    ok = .false.
    if (node < 1 .or. node > size(doc%nodes)) return
    kind = json_kind(doc, node)
    if (kind == 'T') then
      value = .true.
      ok = .true.
    else if (kind == 'F') then
      value = .false.
      ok = .true.
    end if
  end subroutine

  logical function corr_null(doc, node) result(is_null)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    is_null = .false.
    if (node < 1 .or. node > size(doc%nodes)) then
      is_null = .true.
      return
    end if
    is_null = json_kind(doc, node) == 'Z'
  end function

  integer function corr_field(doc, node, key) result(field)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    field = json_get(doc, node, key)
  end function

  function corr_child_text(doc, node) result(output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable :: output
    if (node < 1 .or. node > size(doc%nodes)) then
      output = 'null'
    else
      output = corr_canonical(doc, node)
    end if
  end function
end module praxo_correlation_json
