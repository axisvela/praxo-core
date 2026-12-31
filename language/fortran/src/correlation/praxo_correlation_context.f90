module praxo_correlation_context
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_profile
  use praxo_correlation_snapshot_util
  implicit none
  private
  public :: correlation_resolve_context, correlation_project
  character(len=16), parameter :: STRING_FIELDS(4) = [ &
    character(len=16) :: 'runId', 'rootRunId', 'sessionId', 'parentRunId']
  character(len=16), parameter :: REF_NAMES(5) = [ &
    character(len=16) :: 'scopeRef', 'correlationRef', 'sessionRef', 'processRef', &
    'checkpointRef']
contains
  subroutine correlation_resolve_context(explicit, ambient, untrusted_explicit, &
      result_json, error)
    character(*), intent(in) :: explicit, ambient
    logical, intent(in) :: untrusted_explicit
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: e_json, a_json, out
    logical :: e_absent, a_absent, first, conflict
    type(json_document) :: e_doc, a_doc
    integer :: i, node
    result_json = ''
    e_absent = corr_absent_json(explicit)
    a_absent = corr_absent_json(ambient)
    if (e_absent .and. a_absent) then
      call correlation_fail(error, CORRELATION_INVALID, 'no context provided')
      return
    end if
    if (.not. a_absent) then
      call correlation_validate(ambient, .false., a_json, error)
      if (error%failed()) return
    else
      a_json = ''
    end if
    if (.not. e_absent) then
      call correlation_validate(explicit, untrusted_explicit, e_json, error)
      if (error%failed()) return
    else
      e_json = ''
    end if
    if (e_absent) then
      result_json = a_json
      return
    end if
    if (a_absent) then
      result_json = e_json
      return
    end if
    call corr_parse_value(e_json, e_doc, error)
    if (error%failed()) return
    call corr_parse_value(a_json, a_doc, error)
    if (error%failed()) return
    conflict = .false.
    do i = 1, size(STRING_FIELDS)
      node = corr_field(e_doc, 1, trim(STRING_FIELDS(i)))
      if (node == 0) cycle
      if (json_kind(e_doc, node) /= 'S') cycle
      call check_string_conflict(a_doc, trim(STRING_FIELDS(i)), &
        json_text(e_doc, node), conflict)
    end do
    if (conflict) then
      call correlation_fail(error, CORRELATION_CONFLICT, &
        'explicit and ambient disagree on identity')
      return
    end if
    do i = 1, size(REF_NAMES)
      call check_ref_conflict(a_doc, e_doc, trim(REF_NAMES(i)), conflict, error)
      if (error%failed()) return
    end do
    if (conflict) then
      call correlation_fail(error, CORRELATION_CONFLICT, &
        'explicit and ambient disagree on reference')
      return
    end if
    out = '{'
    first = .true.
    do i = 1, size(STRING_FIELDS)
      call append_field(e_doc, a_doc, trim(STRING_FIELDS(i)), out, first)
    end do
    call append_field(e_doc, a_doc, 'actionId', out, first)
    call append_field(e_doc, a_doc, 'attemptId', out, first)
    do i = 1, size(REF_NAMES)
      call append_field(e_doc, a_doc, trim(REF_NAMES(i)), out, first)
    end do
    call append_field(e_doc, a_doc, 'domainRefs', out, first)
    call append_field(e_doc, a_doc, 'causalLinks', out, first)
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine

  subroutine check_string_conflict(doc, key, value, conflict)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: key, value
    logical, intent(inout) :: conflict
    integer :: node
    node = corr_field(doc, 1, key)
    if (node == 0) return
    if (json_kind(doc, node) /= 'S') return
    if (.not. same_string(json_text(doc, node), value)) conflict = .true.
  end subroutine

  subroutine check_ref_conflict(a_doc, e_doc, key, conflict, error)
    type(json_document), intent(in) :: a_doc, e_doc
    character(*), intent(in) :: key
    logical, intent(inout) :: conflict
    type(sdk_error), intent(inout) :: error
    integer :: an, en
    character(:), allocatable :: a_key, e_key
    logical :: a_present, e_present
    an = corr_field(a_doc, 1, key)
    en = corr_field(e_doc, 1, key)
    if (an == 0 .or. en == 0) return
    a_present = .false.; e_present = .false.
    call ref_key_of(corr_child_text(a_doc, an), a_key, a_present, error)
    if (error%failed()) return
    call ref_key_of(corr_child_text(e_doc, en), e_key, e_present, error)
    if (error%failed()) return
    if (a_present .and. e_present .and. .not. same_string(a_key, e_key)) conflict = .true.
  end subroutine

  subroutine ref_key_of(ref_json, key, ok, error)
    character(*), intent(in) :: ref_json
    character(:), allocatable, intent(out) :: key
    logical, intent(out) :: ok
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: validated
    call correlation_validate_ref_full(ref_json, '', .false., validated, key, error)
    ok = .not. error%failed()
    if (.not. ok) key = ''
  end subroutine

  subroutine append_field(preferred, fallback, key, out, first)
    type(json_document), intent(in) :: preferred, fallback
    character(*), intent(in) :: key
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    integer :: node
    node = corr_field(preferred, 1, key)
    if (node == 0) node = corr_field(fallback, 1, key)
    if (node == 0) return
    if (node == corr_field(preferred, 1, key)) then
      call corr_member(out, first, key, corr_child_text(preferred, node))
    else
      call corr_member(out, first, key, corr_child_text(fallback, node))
    end if
  end subroutine

  subroutine correlation_project(snapshot, include_scope_ref, include_domain_refs, &
      result_json, error)
    character(*), intent(in) :: snapshot
    logical, intent(in) :: include_scope_ref, include_domain_refs
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: snap_json, out, projected, items, link_text
    character(:), allocatable :: ltype, target_text
    logical :: first, ok
    type(json_document) :: doc, link_doc
    integer, allocatable :: children(:)
    integer :: i, node, tnode
    result_json = ''
    call correlation_validate(snapshot, .false., snap_json, error)
    if (error%failed()) return
    call corr_parse_value(snap_json, doc, error)
    if (error%failed()) return
    out = '{'
    first = .true.
    call corr_member(out, first, 'specVersion', corr_quote(CORRELATION_SPEC_VERSION))
    do i = 1, 6
      call append_string_member(doc, trim(string_name(i)), out, first)
    end do
    do i = 1, 4
      node = corr_field(doc, 1, trim(project_ref_name(i)))
      if (node == 0) cycle
      call correlation_project_ref(corr_child_text(doc, node), projected, error)
      if (error%failed()) return
      call corr_member(out, first, trim(project_ref_name(i)), projected)
    end do
    if (include_scope_ref) then
      node = corr_field(doc, 1, 'scopeRef')
      if (node > 0) then
        call correlation_project_ref(corr_child_text(doc, node), projected, error)
        if (error%failed()) return
        call corr_member(out, first, 'scopeRef', projected)
      end if
    end if
    if (include_domain_refs) then
      node = corr_field(doc, 1, 'domainRefs')
      if (node > 0) then
        children = json_children(doc, node)
        items = '['
        do i = 1, size(children)
          call correlation_project_ref(corr_child_text(doc, children(i)), projected, error)
          if (error%failed()) return
          if (i > 1) items = items//','
          items = items//projected
        end do
        items = items//']'
        call corr_member(out, first, 'domainRefs', items)
      end if
    end if
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      children = json_children(doc, node)
      items = '['
      do i = 1, size(children)
        call corr_parse_value(corr_child_text(doc, children(i)), link_doc, error)
        if (error%failed()) return
        tnode = corr_field(link_doc, 1, 'type')
        ltype = corr_quote(json_text(link_doc, tnode))
        tnode = corr_field(link_doc, 1, 'target')
        target_text = corr_child_text(link_doc, tnode)
        call correlation_project_ref(target_text, projected, error)
        if (error%failed()) return
        link_text = '{"type":'//ltype//',"target":'//projected//'}'
        if (i > 1) items = items//','
        items = items//link_text
      end do
      items = items//']'
      call corr_member(out, first, 'causalLinks', items)
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'projection serialization failed')
  end subroutine

  subroutine append_string_member(doc, key, out, first)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: key
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    integer :: node
    node = corr_field(doc, 1, key)
    if (node == 0) return
    if (json_kind(doc, node) /= 'S') return
    call corr_member(out, first, key, corr_quote(json_text(doc, node)))
  end subroutine

  function string_name(index) result(name)
    integer, intent(in) :: index
    character(len=16) :: name
    select case (index)
    case (1); name = 'runId'
    case (2); name = 'rootRunId'
    case (3); name = 'parentRunId'
    case (4); name = 'actionId'
    case (5); name = 'attemptId'
    case default; name = 'sessionId'
    end select
  end function

  function project_ref_name(index) result(name)
    integer, intent(in) :: index
    character(len=16) :: name
    select case (index)
    case (1); name = 'correlationRef'
    case (2); name = 'sessionRef'
    case (3); name = 'processRef'
    case default; name = 'checkpointRef'
    end select
  end function
end module praxo_correlation_context
