module praxo_correlation_profile
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  implicit none
  private
  public :: correlation_validate, correlation_validate_ref, correlation_validate_ref_typed
  public :: correlation_validate_link, correlation_project_ref
  public :: correlation_validate_ref_full, correlation_validate_link_full
  public :: correlation_snapshot_allowed_key, correlation_causal_limits
  public :: CORRELATION_MAX_SNAPSHOT_BYTES, CORRELATION_MAX_DOMAIN_REFS
  public :: CORRELATION_MAX_CAUSAL_LINKS, CORRELATION_MAX_REF_ID
  public :: CORRELATION_MAX_REF_VERSION

  integer, parameter :: CORRELATION_MAX_SNAPSHOT_BYTES = 4096
  integer, parameter :: CORRELATION_MAX_DOMAIN_REFS = 32
  integer, parameter :: CORRELATION_MAX_CAUSAL_LINKS = 16
  integer, parameter :: CORRELATION_MAX_REF_ID = 256
  integer, parameter :: CORRELATION_MAX_REF_VERSION = 64
  character(len=16), parameter :: REF_FIELD_NAMES(5) = [ &
    character(len=16) :: 'scopeRef', 'correlationRef', 'sessionRef', 'processRef', &
    'checkpointRef']
  character(len=16), parameter :: REF_FIELD_TYPES(5) = [ &
    character(len=16) :: 'scope', 'correlation', 'session', 'process', 'checkpoint']
  character(len=16), parameter :: STRING_FIELDS(6) = [ &
    character(len=16) :: 'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', &
    'sessionId']
  character(len=16), parameter :: SNAPSHOT_KEYS(13) = [ &
    character(len=16) :: 'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', &
    'sessionId', 'scopeRef', 'correlationRef', 'sessionRef', 'processRef', &
    'checkpointRef', 'domainRefs', 'causalLinks']
contains
  logical function correlation_snapshot_allowed_key(key) result(ok)
    character(*), intent(in) :: key
    integer :: i
    ok = .false.
    do i = 1, size(SNAPSHOT_KEYS)
      if (same_string(key, trim(SNAPSHOT_KEYS(i)))) then
        ok = .true.
        return
      end if
    end do
  end function

  subroutine correlation_causal_limits(ltype, ok)
    character(*), intent(in) :: ltype
    logical, intent(out) :: ok
    ok = correlation_edge_exists(ltype)
  end subroutine

  subroutine correlation_validate_ref(ref_json, untrusted, result_json, error)
    character(*), intent(in) :: ref_json
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: key
    call correlation_validate_ref_full(ref_json, '', untrusted, result_json, key, error)
  end subroutine

  subroutine correlation_validate_ref_typed(ref_json, expected_type, untrusted, &
      result_json, error)
    character(*), intent(in) :: ref_json, expected_type
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: key
    call correlation_validate_ref_full(ref_json, expected_type, untrusted, result_json, &
      key, error)
  end subroutine

  subroutine correlation_validate_ref_full(ref_json, expected_type, untrusted, &
      result_json, key, error)
    character(*), intent(in) :: ref_json, expected_type
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json, key
    type(sdk_error), intent(inout) :: error
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: i, node
    character(:), allocatable :: source, rtype, rid, version, out
    logical :: verified, present_version, ok
    result_json = ''
    key = ''
    call corr_parse_value(ref_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'ref must be an object')
      return
    end if
    children = json_children(doc, 1)
    do i = 1, size(children)
      if (.not. ref_key_allowed(doc%nodes(children(i))%name)) then
        call correlation_fail(error, CORRELATION_INVALID, 'ref contains unknown fields')
        return
      end if
    end do
    node = corr_field(doc, 1, 'source')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'ref source invalid')
      return
    end if
    source = json_text(doc, node)
    if (.not. correlation_source_valid(source)) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref source invalid')
      return
    end if
    node = corr_field(doc, 1, 'type')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'ref type not in frozen enum')
      return
    end if
    rtype = json_text(doc, node)
    if (.not. correlation_ref_type_valid(rtype)) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref type not in frozen enum')
      return
    end if
    if (len(expected_type) > 0) then
      if (.not. same_string(trim(expected_type), rtype)) then
        call correlation_fail(error, CORRELATION_INVALID, 'ref type not allowed')
        return
      end if
    end if
    node = corr_field(doc, 1, 'id')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'ref id invalid')
      return
    end if
    rid = json_text(doc, node)
    if (len(rid) < 1 .or. len(rid) > CORRELATION_MAX_REF_ID .or. &
        correlation_has_control(rid) .or. .not. correlation_trimmed(rid)) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref id invalid')
      return
    end if
    version = ''
    present_version = .false.
    node = corr_field(doc, 1, 'version')
    if (node > 0) then
      if (json_kind(doc, node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, 'ref version invalid')
        return
      end if
      version = json_text(doc, node)
      if (len(version) < 1 .or. len(version) > CORRELATION_MAX_REF_VERSION .or. &
          correlation_has_control(version)) then
        call correlation_fail(error, CORRELATION_INVALID, 'ref version invalid')
        return
      end if
      present_version = .true.
    end if
    verified = .false.
    node = corr_field(doc, 1, 'verified')
    if (node > 0) then
      call corr_bool(doc, node, verified, ok)
      if (.not. ok) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'ref verified must be a boolean')
        return
      end if
    end if
    if (untrusted) verified = .false.
    out = '{'//corr_quote('source')//':'//corr_quote(source)//','// &
      corr_quote('type')//':'//corr_quote(rtype)//','// &
      corr_quote('id')//':'//corr_quote(rid)
    if (present_version) out = out//','//corr_quote('version')//':'//corr_quote(version)
    if (verified) then
      out = out//','//corr_quote('verified')//':true}'
    else
      out = out//','//corr_quote('verified')//':false}'
    end if
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref serialization failed')
      return
    end if
    key = correlation_ref_key(source, rtype, rid, version)
  end subroutine

  logical function ref_key_allowed(key) result(ok)
    character(*), intent(in) :: key
    ok = same_string(key, 'source') .or. same_string(key, 'type') .or. &
      same_string(key, 'id') .or. same_string(key, 'version') .or. &
      same_string(key, 'verified')
  end function

  subroutine correlation_validate_link(link_json, untrusted, result_json, error)
    character(*), intent(in) :: link_json
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: key
    call correlation_validate_link_full(link_json, untrusted, result_json, key, error)
  end subroutine

  subroutine correlation_validate_link_full(link_json, untrusted, result_json, key, error)
    character(*), intent(in) :: link_json
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json, key
    type(sdk_error), intent(inout) :: error
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: i, node, target_node, type_node
    character(:), allocatable :: ltype, rtype, target_json, out, ref_key_value
    logical :: ok
    result_json = ''
    key = ''
    call corr_parse_value(link_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'causal link must have exactly type and target')
      return
    end if
    children = json_children(doc, 1)
    if (size(children) /= 2) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'causal link must have exactly type and target')
      return
    end if
    do i = 1, 2
      if (.not. (same_string(doc%nodes(children(i))%name, 'type') .or. &
          same_string(doc%nodes(children(i))%name, 'target'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'causal link must have exactly type and target')
        return
      end if
    end do
    node = corr_field(doc, 1, 'type')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'causal edge type not in frozen enum')
      return
    end if
    ltype = json_text(doc, node)
    if (.not. correlation_edge_exists(ltype)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'causal edge type not in frozen enum')
      return
    end if
    target_node = corr_field(doc, 1, 'target')
    if (target_node == 0 .or. json_kind(doc, target_node) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'ref must be an object')
      return
    end if
    type_node = corr_field(doc, target_node, 'type')
    if (type_node == 0 .or. json_kind(doc, type_node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'ref type not in frozen enum')
      return
    end if
    rtype = json_text(doc, type_node)
    if (.not. correlation_edge_allows(ltype, rtype)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ref type not allowed for this field or edge')
      return
    end if
    target_json = corr_child_text(doc, target_node)
    call correlation_validate_ref_full(target_json, '', untrusted, out, ref_key_value, error)
    if (error%failed()) return
    result_json = '{"type":'//corr_quote(ltype)//',"target":'//out//'}'
    result_json = corr_canonical_text(result_json, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'link serialization failed')
      return
    end if
    key = correlation_link_key(ltype, ref_key_value)
  end subroutine

  subroutine correlation_validate(snapshot_json, untrusted, result_json, error)
    character(*), intent(in) :: snapshot_json
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: i, node, n
    character(:), allocatable :: out, out_ref, out_link, seen_key
    character(:), allocatable :: seen_refs(:), seen_links(:), items_text
    character(:), allocatable :: allowed_type
    logical :: ok, first, has_run, has_parent
    result_json = ''
    call corr_parse_value(snapshot_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'snapshot must be an object')
      return
    end if
    children = json_children(doc, 1)
    do i = 1, size(children)
      if (.not. correlation_snapshot_allowed_key(doc%nodes(children(i))%name)) then
        call correlation_fail(error, CORRELATION_INVALID, 'snapshot contains unknown fields')
        return
      end if
    end do
    out = '{'
    first = .true.
    do i = 1, size(STRING_FIELDS)
      call append_snapshot_string(doc, trim(STRING_FIELDS(i)), out, first, error)
      if (error%failed()) return
    end do
    node = corr_field(doc, 1, 'runId')
    has_run = node > 0
    node = corr_field(doc, 1, 'parentRunId')
    has_parent = node > 0
    if (has_run .and. has_parent) then
      if (same_string(json_text(doc, corr_field(doc, 1, 'runId')), &
          json_text(doc, corr_field(doc, 1, 'parentRunId')))) then
        call correlation_fail(error, CORRELATION_INVALID, 'run cannot be its own parent')
        return
      end if
    end if
    do i = 1, size(REF_FIELD_NAMES)
      node = corr_field(doc, 1, trim(REF_FIELD_NAMES(i)))
      if (node == 0) cycle
      if (json_kind(doc, node) == 'Z') then
        call correlation_fail(error, CORRELATION_INVALID, &
          trim(REF_FIELD_NAMES(i))//' must be omitted when absent, not null')
        return
      end if
      allowed_type = trim(REF_FIELD_TYPES(i))
      call correlation_validate_ref_full(corr_child_text(doc, node), allowed_type, &
        untrusted, out_ref, seen_key, error)
      if (error%failed()) return
      call append_member(out, first, trim(REF_FIELD_NAMES(i)), out_ref)
    end do
    node = corr_field(doc, 1, 'domainRefs')
    if (node > 0) then
      if (json_kind(doc, node) /= 'A') then
        call correlation_fail(error, CORRELATION_INVALID, 'domainRefs exceeds limit')
        return
      end if
      children = json_children(doc, node)
      if (size(children) > CORRELATION_MAX_DOMAIN_REFS) then
        call correlation_fail(error, CORRELATION_INVALID, 'domainRefs exceeds limit')
        return
      end if
      allocate(character(len=1) :: seen_refs(0))
      items_text = '['
      n = 0
      do i = 1, size(children)
        call correlation_validate_ref_full(corr_child_text(doc, children(i)), '', &
          untrusted, out_ref, seen_key, error)
        if (error%failed()) return
        if (key_in_list(seen_refs, seen_key)) cycle
        call append_text_list(seen_refs, seen_key)
        n = n + 1
        if (n > 1) items_text = items_text//','
        items_text = items_text//out_ref
      end do
      items_text = items_text//']'
      if (n > 0) call append_member(out, first, 'domainRefs', items_text)
    end if
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      if (json_kind(doc, node) /= 'A') then
        call correlation_fail(error, CORRELATION_INVALID, 'causalLinks exceeds limit')
        return
      end if
      children = json_children(doc, node)
      if (size(children) > CORRELATION_MAX_CAUSAL_LINKS) then
        call correlation_fail(error, CORRELATION_INVALID, 'causalLinks exceeds limit')
        return
      end if
      allocate(character(len=1) :: seen_links(0))
      items_text = '['
      n = 0
      do i = 1, size(children)
        call correlation_validate_link_full(corr_child_text(doc, children(i)), &
          untrusted, out_link, seen_key, error)
        if (error%failed()) return
        if (key_in_list(seen_links, seen_key)) cycle
        call append_text_list(seen_links, seen_key)
        n = n + 1
        if (n > 1) items_text = items_text//','
        items_text = items_text//out_link
      end do
      items_text = items_text//']'
      if (n > 0) call append_member(out, first, 'causalLinks', items_text)
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'snapshot serialization failed')
      return
    end if
    if (len(result_json) > CORRELATION_MAX_SNAPSHOT_BYTES) then
      call correlation_fail(error, CORRELATION_INVALID, 'snapshot exceeds byte budget')
      return
    end if
  end subroutine

  subroutine append_snapshot_string(doc, key, out, first, error)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: key
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    type(sdk_error), intent(inout) :: error
    integer :: node
    character(:), allocatable :: value
    node = corr_field(doc, 1, key)
    if (node == 0) return
    if (json_kind(doc, node) /= 'S') then
      if (same_string(key, 'sessionId')) then
        call correlation_fail(error, CORRELATION_INVALID, 'sessionId invalid')
      else if (same_string(key, 'runId')) then
        call correlation_fail(error, CORRELATION_INVALID, 'id must be a non-empty trimmed string')
      else
        call correlation_fail(error, CORRELATION_INVALID, 'id must be a non-empty trimmed string')
      end if
      return
    end if
    value = json_text(doc, node)
    if (same_string(key, 'sessionId')) then
      if (.not. correlation_session_valid(value)) then
        call correlation_fail(error, CORRELATION_INVALID, 'sessionId invalid')
        return
      end if
    else
      if (.not. correlation_id_valid(value)) then
        call correlation_fail(error, CORRELATION_INVALID, 'id format rejected')
        return
      end if
    end if
    call append_member(out, first, key, corr_quote(value))
  end subroutine

  subroutine append_member(out, first, key, value)
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    character(*), intent(in) :: key, value
    if (.not. first) out = out//','
    out = out//corr_quote(key)//':'//value
    first = .false.
  end subroutine

  logical function key_in_list(items, key) result(found)
    character(:), allocatable, intent(in) :: items(:)
    character(*), intent(in) :: key
    integer :: i
    found = .false.
    do i = 1, size(items)
      if (items(i) == key) then
        found = .true.
        return
      end if
    end do
  end function

  subroutine append_text_list(items, value)
    character(:), allocatable, intent(inout) :: items(:)
    character(*), intent(in) :: value
    character(:), allocatable :: expanded(:)
    integer :: n
    n = size(items)
    allocate(character(len=512) :: expanded(n + 1))
    if (n > 0) expanded(:n) = items
    expanded(n + 1) = value
    call move_alloc(expanded, items)
  end subroutine

  subroutine correlation_project_ref(ref_json, result_json, error)
    character(*), intent(in) :: ref_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: out, key, validated
    integer :: node
    logical :: ok
    result_json = ''
    call correlation_validate_ref_full(ref_json, '', .false., validated, key, error)
    if (error%failed()) return
    call corr_parse_value(validated, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'source')
    out = '{"source":'//corr_quote(json_text(doc, node))
    node = corr_field(doc, 1, 'type')
    out = out//',"type":'//corr_quote(json_text(doc, node))
    node = corr_field(doc, 1, 'id')
    out = out//',"id":'//corr_quote(json_text(doc, node))
    node = corr_field(doc, 1, 'version')
    if (node > 0) out = out//',"version":'//corr_quote(json_text(doc, node))
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'ref projection failed')
  end subroutine
end module praxo_correlation_profile
