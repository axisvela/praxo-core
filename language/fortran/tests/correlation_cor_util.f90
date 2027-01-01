module correlation_cor_util
  use praxo_types, only: sdk_error
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_json, only: corr_parse, corr_field, corr_canonical, corr_quote
  implicit none
  private
  public :: corr_parse_or_stop, field_str, field_child, field_exists, array_count
  public :: link_types_array, link_target_ids_array, ref_versions_array
  public :: domain_refs_count, links_count, bool_json, reset_error, error_code_text
  public :: array_item_str, array_item_child
contains
  subroutine corr_parse_or_stop(text, doc)
    character(*), intent(in) :: text
    type(json_document), intent(out) :: doc
    logical :: ok
    ok = corr_parse(text, doc)
    if (.not. ok) then
      write(*, '(a)') 'unexpected non-JSON: '//trim(text)
      error stop 7
    end if
  end subroutine

  function field_str(doc, node, key) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    character(:), allocatable :: value
    integer :: field
    value = ''
    field = corr_field(doc, node, key)
    if (field > 0 .and. json_kind(doc, field) == 'S') value = json_text(doc, field)
  end function

  function field_child(doc, node, key) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    character(:), allocatable :: value
    integer :: field
    field = corr_field(doc, node, key)
    if (field == 0) then
      value = 'null'
    else
      value = corr_canonical(doc, field)
    end if
  end function

  logical function field_exists(doc, node, key) result(present)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    present = corr_field(doc, node, key) > 0
  end function

  integer function array_count(doc, node, key) result(count)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    integer :: field
    count = 0
    field = corr_field(doc, node, key)
    if (field == 0) return
    if (json_kind(doc, field) /= 'A') return
    count = size(json_children(doc, field))
  end function

  function array_item_str(doc, node, key, index) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    integer, intent(in) :: index
    character(:), allocatable :: value
    integer :: field
    integer, allocatable :: children(:)
    value = ''
    field = corr_field(doc, node, key)
    if (field == 0) return
    children = json_children(doc, field)
    if (index < 1 .or. index > size(children)) return
    if (json_kind(doc, children(index)) == 'S') value = json_text(doc, children(index))
  end function

  function array_item_child(doc, node, key, index) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    integer, intent(in) :: index
    character(:), allocatable :: value
    integer :: field
    integer, allocatable :: children(:)
    value = 'null'
    field = corr_field(doc, node, key)
    if (field == 0) return
    children = json_children(doc, field)
    if (index < 1 .or. index > size(children)) return
    value = corr_canonical(doc, children(index))
  end function

  function link_types_array(snapshot_text) result(output)
    character(*), intent(in) :: snapshot_text
    character(:), allocatable :: output
    type(json_document) :: doc
    integer :: node, i, field
    integer, allocatable :: children(:)
    call corr_parse_or_stop(snapshot_text, doc)
    output = '['
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      children = json_children(doc, node)
      do i = 1, size(children)
        if (i > 1) output = output//','
        field = corr_field(doc, children(i), 'type')
        output = output//corr_quote(json_text(doc, field))
      end do
    end if
    output = output//']'
  end function

  function link_target_ids_array(snapshot_text) result(output)
    character(*), intent(in) :: snapshot_text
    character(:), allocatable :: output
    type(json_document) :: doc
    integer :: node, i, target, id_node
    integer, allocatable :: children(:)
    call corr_parse_or_stop(snapshot_text, doc)
    output = '['
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      children = json_children(doc, node)
      do i = 1, size(children)
        if (i > 1) output = output//','
        target = corr_field(doc, children(i), 'target')
        id_node = corr_field(doc, target, 'id')
        output = output//corr_quote(json_text(doc, id_node))
      end do
    end if
    output = output//']'
  end function

  function ref_versions_array(snapshot_text) result(output)
    character(*), intent(in) :: snapshot_text
    character(:), allocatable :: output
    type(json_document) :: doc
    integer :: node, i, version_node
    integer, allocatable :: children(:)
    call corr_parse_or_stop(snapshot_text, doc)
    output = '['
    node = corr_field(doc, 1, 'domainRefs')
    if (node > 0) then
      children = json_children(doc, node)
      do i = 1, size(children)
        if (i > 1) output = output//','
        version_node = corr_field(doc, children(i), 'version')
        output = output//corr_quote(json_text(doc, version_node))
      end do
    end if
    output = output//']'
  end function

  integer function domain_refs_count(snapshot_text) result(count)
    character(*), intent(in) :: snapshot_text
    type(json_document) :: doc
    call corr_parse_or_stop(snapshot_text, doc)
    count = array_count(doc, 1, 'domainRefs')
  end function

  integer function links_count(snapshot_text) result(count)
    character(*), intent(in) :: snapshot_text
    type(json_document) :: doc
    call corr_parse_or_stop(snapshot_text, doc)
    count = array_count(doc, 1, 'causalLinks')
  end function

  function bool_json(value) result(text)
    logical, intent(in) :: value
    character(:), allocatable :: text
    if (value) then
      text = 'true'
    else
      text = 'false'
    end if
  end function

  subroutine reset_error(error)
    type(sdk_error), intent(inout) :: error
    error%code = ''
    error%message = ''
  end subroutine

  function error_code_text(error) result(code)
    type(sdk_error), intent(in) :: error
    character(:), allocatable :: code
    code = ''
    if (allocated(error%code)) code = error%code
  end function
end module correlation_cor_util
