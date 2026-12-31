module praxo_correlation_envelope
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_profile
  use praxo_correlation_snapshot_util
  implicit none
  private
  public :: correlation_encode_envelope, correlation_decode_envelope
  public :: correlation_encode_worker, correlation_decode_worker
  public :: correlation_encode_mcp_meta, correlation_decode_mcp_meta
  public :: correlation_adopt_context, correlation_adopt_worker_context
  public :: correlation_adopt_mcp_context
  integer, parameter :: MAX_ENVELOPE_BYTES = 4096
  integer, parameter :: MAX_PROPAGATION_LINKS = 8
  integer, parameter :: MAX_WORKER_DOMAIN_REFS = 8
  character(len=24), parameter :: ENVELOPE_KEYS(11) = [ &
    character(len=24) :: 'kind', 'version', 'runId', 'rootRunId', 'sessionId', &
    'correlationRef', 'sessionRef', 'processRef', 'checkpointRef', 'domainRefs', &
    'causalLinks']
  character(len=24), parameter :: ENVELOPE_REFS(4) = [ &
    character(len=24) :: 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef']
contains
  logical function envelope_key_allowed(key) result(ok)
    character(*), intent(in) :: key
    integer :: i
    ok = .false.
    do i = 1, size(ENVELOPE_KEYS)
      if (same_string(key, trim(ENVELOPE_KEYS(i)))) then
        ok = .true.
        return
      end if
    end do
  end function

  subroutine correlation_encode_envelope(snapshot_json, result_json, error)
    character(*), intent(in) :: snapshot_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: validated, out, value, projected, items, link_text
    character(:), allocatable :: target_json, target_projected
    type(json_document) :: doc, link_doc
    integer, allocatable :: children(:)
    integer :: i, node, type_node, target_node
    logical :: present, ok
    result_json = ''
    call correlation_validate(snapshot_json, .false., validated, error)
    if (error%failed()) return
    call corr_parse_value(validated, doc, error)
    if (error%failed()) return
    call corr_get_string(doc, 1, 'runId', present, value)
    if (.not. present) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'propagated snapshot requires runId and rootRunId')
      return
    end if
    out = '{"kind":'//corr_quote(CORRELATION_PROPAGATION_KIND)//',"version":'// &
      corr_quote(CORRELATION_PROPAGATION_VERSION)//',"runId":'//corr_quote(value)
    call corr_get_string(doc, 1, 'rootRunId', present, value)
    if (.not. present) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'propagated snapshot requires runId and rootRunId')
      return
    end if
    out = out//',"rootRunId":'//corr_quote(value)
    call corr_get_string(doc, 1, 'sessionId', present, value)
    if (present) out = out//',"sessionId":'//corr_quote(value)
    do i = 1, size(ENVELOPE_REFS)
      call corr_get_child(doc, 1, trim(ENVELOPE_REFS(i)), present, value)
      if (.not. present) cycle
      call correlation_project_ref(value, projected, error)
      if (error%failed()) return
      out = out//','//corr_quote(trim(ENVELOPE_REFS(i)))//':'//projected
    end do
    node = corr_field(doc, 1, 'domainRefs')
    if (node > 0) then
      children = json_children(doc, node)
      if (size(children) > MAX_WORKER_DOMAIN_REFS) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'domainRefs exceeds propagation limit')
        return
      end if
      items = '['
      do i = 1, size(children)
        call correlation_project_ref(corr_child_text(doc, children(i)), &
          projected, error)
        if (error%failed()) return
        if (i > 1) items = items//','
        items = items//projected
      end do
      items = items//']'
      out = out//',"domainRefs":'//items
    end if
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      children = json_children(doc, node)
      if (size(children) > MAX_PROPAGATION_LINKS) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'causalLinks exceeds propagation limit')
        return
      end if
      items = '['
      do i = 1, size(children)
        call corr_parse_value(corr_child_text(doc, children(i)), link_doc, error)
        if (error%failed()) return
        type_node = corr_field(link_doc, 1, 'type')
        target_node = corr_field(link_doc, 1, 'target')
        if (type_node == 0 .or. target_node == 0) then
          call correlation_fail(error, CORRELATION_INVALID, 'causal link invalid')
          return
        end if
        target_json = corr_child_text(link_doc, target_node)
        call correlation_project_ref(target_json, target_projected, error)
        if (error%failed()) return
        link_text = '{"type":'//corr_quote(json_text(link_doc, type_node))// &
          ',"target":'//target_projected//'}'
        if (i > 1) items = items//','
        items = items//link_text
      end do
      items = items//']'
      out = out//',"causalLinks":'//items
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'envelope serialization failed')
      return
    end if
    if (len(result_json) > MAX_ENVELOPE_BYTES) then
      call correlation_fail(error, CORRELATION_INVALID, 'envelope exceeds byte budget')
      return
    end if
  end subroutine

  subroutine correlation_decode_envelope(envelope_json, result_json, error)
    character(*), intent(in) :: envelope_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: i, node
    character(:), allocatable :: key, out
    logical :: first, present
    result_json = ''
    call corr_parse_value(envelope_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'envelope must be an object')
      return
    end if
    children = json_children(doc, 1)
    do i = 1, size(children)
      key = doc%nodes(children(i))%name
      if (.not. envelope_key_allowed(key)) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'envelope contains unknown fields')
        return
      end if
    end do
    node = corr_field(doc, 1, 'kind')
    if (node == 0 .or. json_kind(doc, node) /= 'S' .or. &
        .not. same_string(json_text(doc, node), CORRELATION_PROPAGATION_KIND)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'envelope kind or version mismatch')
      return
    end if
    node = corr_field(doc, 1, 'version')
    if (node == 0 .or. json_kind(doc, node) /= 'S' .or. &
        .not. same_string(json_text(doc, node), CORRELATION_PROPAGATION_VERSION)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'envelope kind or version mismatch')
      return
    end if
    if (corr_byte_len(envelope_json) > MAX_ENVELOPE_BYTES) then
      call correlation_fail(error, CORRELATION_INVALID, 'envelope exceeds byte budget')
      return
    end if
    out = '{'
    first = .true.
    call copy_envelope_scalar(doc, 'runId', out, first)
    call copy_envelope_scalar(doc, 'rootRunId', out, first)
    call copy_envelope_scalar(doc, 'sessionId', out, first)
    if (corr_field(doc, 1, 'runId') == 0 .or. corr_field(doc, 1, 'rootRunId') == 0) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'envelope requires runId and rootRunId')
      return
    end if
    do i = 1, size(ENVELOPE_REFS)
      call corr_get_child(doc, 1, trim(ENVELOPE_REFS(i)), present, key)
      if (present) call corr_member(out, first, trim(ENVELOPE_REFS(i)), key)
    end do
    node = corr_field(doc, 1, 'domainRefs')
    if (node > 0) then
      if (json_kind(doc, node) /= 'A') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'envelope domainRefs exceeds propagation limit')
        return
      end if
      children = json_children(doc, node)
      if (size(children) > MAX_WORKER_DOMAIN_REFS) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'envelope domainRefs exceeds propagation limit')
        return
      end if
      key = '['
      do i = 1, size(children)
        if (i > 1) key = key//','
        key = key//corr_child_text(doc, children(i))
      end do
      key = key//']'
      call corr_member(out, first, 'domainRefs', key)
    end if
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      if (json_kind(doc, node) /= 'A') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'envelope causalLinks exceeds propagation limit')
        return
      end if
      children = json_children(doc, node)
      if (size(children) > MAX_PROPAGATION_LINKS) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'envelope causalLinks exceeds propagation limit')
        return
      end if
      key = '['
      do i = 1, size(children)
        if (i > 1) key = key//','
        key = key//corr_child_text(doc, children(i))
      end do
      key = key//']'
      call corr_member(out, first, 'causalLinks', key)
    end if
    out = out//'}'
    call correlation_validate(out, .true., result_json, error)
  end subroutine

  subroutine copy_envelope_scalar(doc, key, out, first)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: key
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    character(:), allocatable :: child
    integer :: node
    node = corr_field(doc, 1, key)
    if (node == 0) return
    child = corr_child_text(doc, node)
    call corr_member(out, first, key, child)
  end subroutine

  subroutine correlation_encode_worker(snapshot_json, result_json, error)
    character(*), intent(in) :: snapshot_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: envelope
    result_json = ''
    call correlation_encode_envelope(snapshot_json, envelope, error)
    if (error%failed()) return
    if (len(envelope) > MAX_ENVELOPE_BYTES) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'worker envelope exceeds byte budget')
      return
    end if
    result_json = corr_quote(envelope)
  end subroutine

  subroutine correlation_decode_worker(payload_json, result_json, error)
    character(*), intent(in) :: payload_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc, inner
    character(:), allocatable :: payload
    logical :: ok
    result_json = ''
    call corr_parse_value(payload_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'worker payload must be a JSON string')
      return
    end if
    payload = json_text(doc, 1)
    if (len(payload) > MAX_ENVELOPE_BYTES) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'worker envelope exceeds byte budget')
      return
    end if
    ok = corr_parse(payload, inner)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'worker payload is not valid JSON')
      return
    end if
    call correlation_decode_envelope(payload, result_json, error)
  end subroutine

  subroutine correlation_encode_mcp_meta(snapshot_json, result_json, error)
    character(*), intent(in) :: snapshot_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: envelope, out
    logical :: ok
    result_json = ''
    call correlation_encode_envelope(snapshot_json, envelope, error)
    if (error%failed()) return
    out = '{'//corr_quote(CORRELATION_MCP_META_KEY)//':'//envelope//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'mcp meta serialization failed')
  end subroutine

  subroutine correlation_decode_mcp_meta(meta_json, result_json, error)
    character(*), intent(in) :: meta_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    integer :: node
    result_json = ''
    call corr_parse_value(meta_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'MCP _meta must be an object')
      return
    end if
    node = corr_field(doc, 1, CORRELATION_MCP_META_KEY)
    if (node == 0) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'MCP _meta missing correlation entry')
      return
    end if
    call correlation_decode_envelope(corr_child_text(doc, node), result_json, error)
  end subroutine

  subroutine ref_key_of(ref_json, key, error)
    character(*), intent(in) :: ref_json
    character(:), allocatable, intent(out) :: key
    type(sdk_error), intent(inout) :: error
    type(json_document) :: doc
    integer :: node
    character(:), allocatable :: source, rtype, rid, version
    key = ''
    call corr_parse_value(ref_json, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'source')
    if (node == 0) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref source invalid')
      return
    end if
    source = json_text(doc, node)
    node = corr_field(doc, 1, 'type')
    if (node == 0) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref type invalid')
      return
    end if
    rtype = json_text(doc, node)
    node = corr_field(doc, 1, 'id')
    if (node == 0) then
      call correlation_fail(error, CORRELATION_INVALID, 'ref id invalid')
      return
    end if
    rid = json_text(doc, node)
    version = ''
    node = corr_field(doc, 1, 'version')
    if (node > 0) version = json_text(doc, node)
    key = correlation_ref_key(source, rtype, rid, version)
  end subroutine

  subroutine correlation_adopt_context(incoming_json, local_run_id_json, &
      session_id_json, host_scope_json, result_json, error)
    character(*), intent(in) :: incoming_json, local_run_id_json
    character(*), intent(in) :: session_id_json, host_scope_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: validated, local_run, incoming_run, out, value
    character(:), allocatable :: rebuilt, links_out(:), link_keys(:), items
    type(json_document) :: doc, link_doc
    integer, allocatable :: children(:)
    integer :: i, j, node, type_node, target_node, n_links, limit
    logical :: present, first, session_value_present
    logical :: duplicate
    character(:), allocatable :: session_value
    character(:), allocatable :: target_json, target_rebuilt, type_value, new_link
    result_json = ''
    call correlation_validate(incoming_json, .true., validated, error)
    if (error%failed()) return
    call corr_parse_value(validated, doc, error)
    if (error%failed()) return
    call corr_get_string(doc, 1, 'runId', present, incoming_run)
    if (.not. present) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'propagated context has no runId')
      return
    end if
    call corr_required_id(local_run_id_json, local_run, error)
    if (error%failed()) return
    if (same_string(local_run, incoming_run)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'adopted runId must differ from propagated runId')
      return
    end if
    call corr_optional_value(session_id_json, session_value_present, session_value, error)
    if (error%failed()) return
    out = '{'
    first = .true.
    call corr_member(out, first, 'runId', corr_quote(local_run))
    call corr_member(out, first, 'rootRunId', corr_quote(local_run))
    if (session_value_present) then
      call corr_member(out, first, 'sessionId', corr_quote(session_value))
    else
      call corr_get_string(doc, 1, 'sessionId', present, value)
      if (present) call corr_member(out, first, 'sessionId', corr_quote(value))
    end if
    do i = 1, size(ENVELOPE_REFS)
      call corr_get_child(doc, 1, trim(ENVELOPE_REFS(i)), present, value)
      if (.not. present) cycle
      call corr_ref_rebuild(value, .false., rebuilt, error)
      if (error%failed()) return
      call corr_member(out, first, trim(ENVELOPE_REFS(i)), rebuilt)
    end do
    if (.not. corr_absent_json(host_scope_json)) then
      call correlation_validate_ref_typed(host_scope_json, 'scope', .false., &
        rebuilt, error)
      if (error%failed()) return
      call corr_member(out, first, 'scopeRef', rebuilt)
    end if
    node = corr_field(doc, 1, 'domainRefs')
    if (node > 0) then
      children = json_children(doc, node)
      limit = min(size(children), MAX_WORKER_DOMAIN_REFS)
      if (limit > 0) then
        items = '['
        do i = 1, limit
          call corr_ref_rebuild(corr_child_text(doc, children(i)), .false., &
            rebuilt, error)
          if (error%failed()) return
          if (i > 1) items = items//','
          items = items//rebuilt
        end do
        items = items//']'
        call corr_member(out, first, 'domainRefs', items)
      end if
    end if
    allocate(character(len=4096) :: links_out(64))
    allocate(character(len=512) :: link_keys(64))
    n_links = 0
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      children = json_children(doc, node)
      do i = 1, size(children)
        call corr_parse_value(corr_child_text(doc, children(i)), link_doc, error)
        if (error%failed()) return
        type_node = corr_field(link_doc, 1, 'type')
        target_node = corr_field(link_doc, 1, 'target')
        if (type_node == 0 .or. target_node == 0) then
          call correlation_fail(error, CORRELATION_INVALID, 'causal link invalid')
          return
        end if
        type_value = json_text(link_doc, type_node)
        target_json = corr_child_text(link_doc, target_node)
        call corr_ref_rebuild(target_json, .false., target_rebuilt, error)
        if (error%failed()) return
        new_link = '{"type":'//corr_quote(type_value)//',"target":'// &
          target_rebuilt//'}'
        n_links = n_links + 1
        links_out(n_links) = new_link
        call ref_key_of(target_json, rebuilt, error)
        if (error%failed()) return
        link_keys(n_links) = correlation_link_key(type_value, rebuilt)
      end do
    end if
    new_link = '{"type":"links-run","target":{"source":'// &
      corr_quote(CORRELATION_OWN_RUN_SOURCE)//',"type":"run","id":'// &
      corr_quote(incoming_run)//',"verified":false}}'
    call ref_key_of('{"source":'//corr_quote(CORRELATION_OWN_RUN_SOURCE)// &
      ',"type":"run","id":'//corr_quote(incoming_run)//',"verified":false}', &
      rebuilt, error)
    if (error%failed()) return
    duplicate = .false.
    do j = 1, n_links
      if (link_keys(j) == correlation_link_key('links-run', rebuilt)) then
        duplicate = .true.
        exit
      end if
    end do
    if (.not. duplicate) then
      n_links = n_links + 1
      links_out(n_links) = new_link
    end if
    if (n_links > CORRELATION_MAX_CAUSAL_LINKS) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'adopted causalLinks exceed snapshot limit')
      return
    end if
    if (n_links > 0) then
      items = '['
      do i = 1, n_links
        if (i > 1) items = items//','
        items = items//trim(links_out(i))
      end do
      items = items//']'
      call corr_member(out, first, 'causalLinks', items)
    end if
    deallocate(links_out, link_keys)
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine

  subroutine correlation_adopt_worker_context(payload_json, local_run_id_json, &
      session_id_json, host_scope_json, result_json, error)
    character(*), intent(in) :: payload_json, local_run_id_json
    character(*), intent(in) :: session_id_json, host_scope_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: snapshot_json
    result_json = ''
    call correlation_decode_worker(payload_json, snapshot_json, error)
    if (error%failed()) return
    call correlation_adopt_context(snapshot_json, local_run_id_json, &
      session_id_json, host_scope_json, result_json, error)
  end subroutine

  subroutine correlation_adopt_mcp_context(meta_json, local_run_id_json, &
      session_id_json, host_scope_json, result_json, error)
    character(*), intent(in) :: meta_json, local_run_id_json
    character(*), intent(in) :: session_id_json, host_scope_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: snapshot_json
    result_json = ''
    call correlation_decode_mcp_meta(meta_json, snapshot_json, error)
    if (error%failed()) return
    call correlation_adopt_context(snapshot_json, local_run_id_json, &
      session_id_json, host_scope_json, result_json, error)
  end subroutine
end module praxo_correlation_envelope
