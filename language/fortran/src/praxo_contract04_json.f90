module praxo_contract04_json
  use iso_fortran_env, only: int64
  use ieee_arithmetic, only: ieee_is_finite
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text, json_equal
  use praxo_contract04_json_parse, only: contract04_parse_any, contract04_json_quote, &
    C04_API_VERSION, C04_SPEC_VERSION, C04_MAX_INPUT, C04_MAX_PORTABLE_INT, &
    contract04_parse_document, contract04_read_file, contract04_promote_version
  implicit none
  private
  public :: C04_API_VERSION, C04_SPEC_VERSION, C04_MAX_INPUT, C04_MAX_PORTABLE_INT
  public :: contract04_parse_any, contract04_parse_document
  public :: contract04_read_file, contract04_promote_version
  public :: contract04_serialize_node, contract04_serialize_with_field
  public :: contract04_merge_patch_text, contract04_json_quote
  public :: contract04_optional_text, contract04_json_int
  public :: contract04_json_equal_nodes

  integer(int64), parameter :: C04_MAX_EXACT_INT = 9007199254740991_int64
contains
  function contract04_optional_text(doc, parent, key) result(output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: parent
    character(*), intent(in) :: key
    character(:), allocatable :: output
    integer :: node
    output = ''
    node = json_get(doc, parent, key)
    if (node > 0 .and. json_kind(doc, node) == 'S') output = json_text(doc, node)
  end function

  subroutine contract04_json_int(doc, node, min_value, max_value, value, ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    integer(int64), intent(in) :: min_value, max_value
    integer(int64), intent(out) :: value
    logical, intent(out) :: ok
    character(:), allocatable :: text
    integer :: i, status
    value = 0_int64
    ok = .false.
    if (json_kind(doc, node) /= 'N') return
    text = json_text(doc, node)
    if (len(text) == 0) return
    do i = 1, len(text)
      if (text(i:i) == '.' .or. text(i:i) == 'e' .or. text(i:i) == 'E') return
    end do
    read(text, *, iostat=status) value
    if (status /= 0) return
    if (value < min_value .or. value > max_value) return
    ok = .true.
  end subroutine

  logical function contract04_json_equal_nodes(a, ai, b, bi) result(equal)
    type(json_document), intent(in) :: a, b
    integer, intent(in) :: ai, bi
    equal = json_equal(a, ai, b, bi)
  end function

  function contract04_serialize_node(doc, node) result(output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable :: output
    output = serialize_plain(doc, node)
  end function

  recursive function serialize_plain(doc, node) result(output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable :: output
    integer, allocatable :: children(:)
    integer :: i
    allocate(children(0))
    select case (json_kind(doc, node))
    case ('S')
      output = contract04_json_quote(json_text(doc, node))
    case ('N', 'T', 'F', 'Z')
      output = json_text(doc, node)
    case ('A', 'O')
      children = json_children(doc, node)
      output = '['
      if (json_kind(doc, node) == 'O') output = '{'
      do i = 1, size(children)
        if (i > 1) output = output//','
        if (json_kind(doc, node) == 'O') then
          output = output//contract04_json_quote(doc%nodes(children(i))%name)//':'
        end if
        output = output//serialize_plain(doc, children(i))
      end do
      if (json_kind(doc, node) == 'O') then
        output = output//'}'
      else
        output = output//']'
      end if
    case default
      output = 'null'
    end select
  end function

  function contract04_serialize_with_field(doc, root, target, key, value_text) result(output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: root, target
    character(*), intent(in) :: key, value_text
    character(:), allocatable :: output
    output = override_node(doc, root, target, key, value_text)
  end function

  recursive function override_node(doc, node, target, key, value_text) result(output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node, target
    character(*), intent(in) :: key, value_text
    character(:), allocatable :: output
    integer, allocatable :: children(:)
    integer :: i
    logical :: replaced
    allocate(children(0))
    if (node == target .and. json_kind(doc, node) == 'O') then
      children = json_children(doc, node)
      output = '{'
      replaced = .false.
      do i = 1, size(children)
        if (i > 1 .or. replaced) then
          if (i > 1) output = output//','
        end if
        if (doc%nodes(children(i))%name == key) then
          output = output//contract04_json_quote(key)//':'//value_text
          replaced = .true.
        else
          output = output//contract04_json_quote(doc%nodes(children(i))%name)//':'// &
            override_node(doc, children(i), target, key, value_text)
        end if
      end do
      if (.not. replaced) then
        if (size(children) > 0) output = output//','
        output = output//contract04_json_quote(key)//':'//value_text
      end if
      output = output//'}'
      return
    end if
    select case (json_kind(doc, node))
    case ('S')
      output = contract04_json_quote(json_text(doc, node))
    case ('N', 'T', 'F', 'Z')
      output = json_text(doc, node)
    case ('A', 'O')
      children = json_children(doc, node)
      output = '['
      if (json_kind(doc, node) == 'O') output = '{'
      do i = 1, size(children)
        if (i > 1) output = output//','
        if (json_kind(doc, node) == 'O') then
          output = output//contract04_json_quote(doc%nodes(children(i))%name)//':'
        end if
        output = output//override_node(doc, children(i), target, key, value_text)
      end do
      if (json_kind(doc, node) == 'O') then
        output = output//'}'
      else
        output = output//']'
      end if
    case default
      output = 'null'
    end select
  end function

  subroutine contract04_merge_patch_text(base_text, patch_text, output, ok)
    character(*), intent(in) :: base_text, patch_text
    character(:), allocatable, intent(out) :: output
    logical, intent(out) :: ok
    type(json_document) :: base_doc, patch_doc
    character(:), allocatable :: code
    output = ''
    call contract04_parse_any(base_text, base_doc, ok, code)
    if (.not. ok) return
    call contract04_parse_any(patch_text, patch_doc, ok, code)
    if (.not. ok) return
    output = merge_nodes(base_doc, 1, patch_doc, 1)
    ok = .true.
  end subroutine

  recursive function merge_nodes(base_doc, base_node, patch_doc, patch_node) result(output)
    type(json_document), intent(in) :: base_doc, patch_doc
    integer, intent(in) :: base_node, patch_node
    character(:), allocatable :: output
    integer, allocatable :: base_children(:), patch_children(:)
    integer :: i, j, pchild, found
    logical :: first
    allocate(base_children(0), patch_children(0))
    if (json_kind(patch_doc, patch_node) /= 'O' .or. &
        json_kind(base_doc, base_node) /= 'O') then
      output = serialize_plain(patch_doc, patch_node)
      return
    end if
    base_children = json_children(base_doc, base_node)
    patch_children = json_children(patch_doc, patch_node)
    output = '{'
    first = .true.
    do i = 1, size(base_children)
      if (.not. first) output = output//','
      first = .false.
      output = output//contract04_json_quote(base_doc%nodes(base_children(i))%name)//':'
      pchild = 0
      do j = 1, size(patch_children)
        if (patch_doc%nodes(patch_children(j))%name == &
            base_doc%nodes(base_children(i))%name) then
          pchild = patch_children(j)
          exit
        end if
      end do
      if (pchild > 0) then
        output = output//merge_nodes(base_doc, base_children(i), patch_doc, pchild)
      else
        output = output//serialize_plain(base_doc, base_children(i))
      end if
    end do
    do i = 1, size(patch_children)
      found = json_get(base_doc, base_node, patch_doc%nodes(patch_children(i))%name)
      if (found > 0) cycle
      if (.not. first) output = output//','
      first = .false.
      output = output//contract04_json_quote(patch_doc%nodes(patch_children(i))%name)//':'// &
        serialize_plain(patch_doc, patch_children(i))
    end do
    output = output//'}'
  end function
end module praxo_contract04_json
