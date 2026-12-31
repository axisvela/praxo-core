module praxo_correlation_snapshot_util
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types, only: correlation_fail, CORRELATION_INVALID, &
    correlation_ref_key
  use praxo_correlation_json, only: corr_field, corr_quote, corr_child_text, &
    corr_required_string, corr_optional_string, corr_parse
  implicit none
  private
  public :: corr_member, corr_get_string, corr_get_child, corr_copy_object
  public :: corr_required_id, corr_optional_value, corr_absent_json
  public :: corr_ref_verified, corr_ref_rebuild, corr_link_target_json
contains
  subroutine corr_member(out, first, key, value)
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    character(*), intent(in) :: key, value
    if (.not. first) out = out//','
    out = out//corr_quote(key)//':'//value
    first = .false.
  end subroutine

  subroutine corr_get_string(doc, node, key, present, value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    logical, intent(out) :: present
    character(:), allocatable, intent(out) :: value
    integer :: field
    present = .false.
    value = ''
    field = corr_field(doc, node, key)
    if (field == 0) return
    present = .true.
    if (json_kind(doc, field) == 'S') value = json_text(doc, field)
  end subroutine

  subroutine corr_get_child(doc, node, key, present, value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    logical, intent(out) :: present
    character(:), allocatable, intent(out) :: value
    integer :: field
    present = .false.
    value = ''
    field = corr_field(doc, node, key)
    if (field == 0) return
    present = .true.
    value = corr_child_text(doc, field)
  end subroutine

  subroutine corr_copy_object(doc, node, out, first, skip_a, skip_b)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    character(*), intent(in) :: skip_a, skip_b
    integer, allocatable :: children(:)
    integer :: i
    children = json_children(doc, node)
    do i = 1, size(children)
      if (len(skip_a) > 0 .and. same_string(doc%nodes(children(i))%name, skip_a)) cycle
      if (len(skip_b) > 0 .and. same_string(doc%nodes(children(i))%name, skip_b)) cycle
      call corr_member(out, first, doc%nodes(children(i))%name, &
        corr_child_text(doc, children(i)))
    end do
  end subroutine

  subroutine corr_required_id(text, value, error)
    character(*), intent(in) :: text
    character(:), allocatable, intent(out) :: value
    type(sdk_error), intent(inout) :: error
    logical :: ok
    value = ''
    call corr_required_string(text, value, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'id must be a non-empty trimmed string')
      return
    end if
    call corr_check_id(value, error)
  end subroutine

  subroutine corr_check_id(value, error)
    character(*), intent(in) :: value
    type(sdk_error), intent(inout) :: error
    if (len(value) < 1 .or. len(value) > 128 .or. &
        value(1:1) == ' ' .or. value(len(value):len(value)) == ' ' .or. &
        has_controls(value)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'id must be a non-empty trimmed string')
      return
    end if
    if (.not. id_chars_valid(value)) then
      call correlation_fail(error, CORRELATION_INVALID, 'id format rejected')
    end if
  end subroutine

  logical function has_controls(value) result(found)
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

  logical function id_chars_valid(value) result(ok)
    character(*), intent(in) :: value
    integer :: i, code
    ok = .true.
    do i = 1, len(value)
      code = iachar(value(i:i))
      if (.not. ((code >= 65 .and. code <= 90) .or. (code >= 97 .and. code <= 122) .or. &
          (code >= 48 .and. code <= 57) .or. code == 46 .or. code == 95 .or. &
          code == 58 .or. code == 45)) then
        ok = .false.
        return
      end if
    end do
  end function

  subroutine corr_optional_value(text, present, value, error)
    character(*), intent(in) :: text
    logical, intent(out) :: present
    character(:), allocatable, intent(out) :: value
    type(sdk_error), intent(inout) :: error
    logical :: ok
    call corr_optional_string(text, present, value, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'string value invalid')
    end if
  end subroutine

  logical function corr_absent_json(text) result(absent)
    character(*), intent(in) :: text
    type(json_document) :: doc
    logical :: ok
    absent = len_trim(text) == 0
    if (absent) return
    call corr_parse_noerror(text, doc, ok)
    if (.not. ok) return
    if (size(doc%nodes) == 1) then
      if (json_kind(doc, 1) == 'Z') absent = .true.
    end if
  end function

  subroutine corr_parse_noerror(text, doc, ok)
    character(*), intent(in) :: text
    type(json_document), intent(out) :: doc
    logical, intent(out) :: ok
    ok = corr_parse(text, doc)
  end subroutine

  subroutine corr_ref_verified(ref_json, error, verified)
    character(*), intent(in) :: ref_json
    type(sdk_error), intent(inout) :: error
    logical, intent(out) :: verified
    type(json_document) :: doc
    integer :: node
    logical :: ok
    verified = .false.
    call corr_parse_noerror(ref_json, doc, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref must be an object')
      return
    end if
    node = corr_field(doc, 1, 'verified')
    if (node > 0) then
      if (json_kind(doc, node) == 'T') verified = .true.
    end if
  end subroutine

  subroutine corr_ref_rebuild(ref_json, verified, out_json, error)
    character(*), intent(in) :: ref_json
    logical, intent(in) :: verified
    character(:), allocatable, intent(out) :: out_json
    type(sdk_error), intent(inout) :: error
    type(json_document) :: doc
    character(:), allocatable :: out
    integer :: node
    logical :: ok
    out_json = ''
    call corr_parse_noerror(ref_json, doc, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref must be an object')
      return
    end if
    out = '{"source":'//corr_quote(json_text(doc, corr_field(doc, 1, 'source')))
    out = out//',"type":'//corr_quote(json_text(doc, corr_field(doc, 1, 'type')))
    out = out//',"id":'//corr_quote(json_text(doc, corr_field(doc, 1, 'id')))
    node = corr_field(doc, 1, 'version')
    if (node > 0) out = out//',"version":'//corr_quote(json_text(doc, node))
    if (verified) then
      out = out//',"verified":true}'
    else
      out = out//',"verified":false}'
    end if
    out_json = out
  end subroutine

  subroutine corr_link_target_json(link_json, out_json, error)
    character(*), intent(in) :: link_json
    character(:), allocatable, intent(out) :: out_json
    type(sdk_error), intent(inout) :: error
    type(json_document) :: doc
    integer :: node
    logical :: ok
    out_json = ''
    call corr_parse_noerror(link_json, doc, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'causal link invalid')
      return
    end if
    node = corr_field(doc, 1, 'target')
    if (node == 0) then
      call correlation_fail(error, CORRELATION_INVALID, 'causal link invalid')
      return
    end if
    out_json = corr_child_text(doc, node)
  end subroutine
end module praxo_correlation_snapshot_util
