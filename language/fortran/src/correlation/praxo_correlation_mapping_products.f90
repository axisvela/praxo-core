module praxo_correlation_mapping_products
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_snapshot_util
  use praxo_correlation_mapping_util
  implicit none
  private
  public :: correlation_map_ref, correlation_map_nomivela_evidence
  public :: correlation_map_eidovela_context
contains
  subroutine correlation_map_ref(product_json, kind_json, record_json, trusted, &
      result_json, error)
    character(*), intent(in) :: product_json, kind_json, record_json
    logical, intent(in) :: trusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: product, kind, core_type, identifier, version
    type(json_document) :: doc
    integer :: node
    logical :: ok, version_present, verified
    result_json = ''
    call corr_required_string(product_json, product, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'unknown product')
      return
    end if
    call corr_required_string(kind_json, kind, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, 'unknown mapping kind')
      return
    end if
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    call map_product_core_type(product, kind, core_type, error)
    if (error%failed()) return
    call map_text(doc, 1, 'id', error, identifier)
    if (error%failed()) return
    version = ''
    version_present = .false.
    node = map_field_node(doc, 1, 'version')
    if (node > 0) then
      call map_text(doc, 1, 'version', error, version)
      if (error%failed()) return
      version_present = .true.
    end if
    verified = .false.
    node = map_field_node(doc, 1, 'verified')
    if (node > 0) then
      call map_bool(doc, 1, 'verified', error, verified)
      if (error%failed()) return
    end if
    call map_ref_from_parts(product, core_type, identifier, version, version_present, &
      verified, trusted, result_json, error)
  end subroutine

  logical function node_truthy(doc, node) result(truthy)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character :: kind
    character(:), allocatable :: text
    truthy = .false.
    if (node < 1 .or. node > size(doc%nodes)) return
    kind = json_kind(doc, node)
    if (kind == 'Z' .or. kind == 'F') return
    if (kind == 'T') then
      truthy = .true.
      return
    end if
    if (kind == 'S') then
      truthy = len(json_text(doc, node)) > 0
      return
    end if
    if (kind == 'A' .or. kind == 'O') then
      truthy = size(json_children(doc, node)) > 0
      return
    end if
    if (kind == 'N') then
      text = json_text(doc, node)
      if (len(text) == 0) return
      truthy = .not. (text == '0' .or. text == '0.0' .or. text == '-0' .or. text == '-0.0')
      return
    end if
  end function

  integer function pick_truthy(doc, node, keys, nkeys) result(field)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node, nkeys
    character(*), intent(in) :: keys(nkeys)
    integer :: i
    field = 0
    do i = 1, nkeys
      field = corr_field(doc, node, keys(i))
      if (field > 0) then
        if (node_truthy(doc, field)) return
      end if
    end do
    field = 0
  end function

  subroutine correlation_map_nomivela_evidence(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: source, correlation_id, evidence_id, version
    character(len=8), parameter :: id_keys(1) = [character(len=8) :: 'id']
    type(json_document) :: doc
    integer :: node, field
    logical :: version_present
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    call map_text(doc, 1, 'source', error, source)
    if (error%failed()) return
    call map_text(doc, 1, 'correlationId', error, correlation_id)
    if (error%failed()) return
    evidence_id = ''
    field = pick_truthy(doc, 1, id_keys, 1)
    if (field > 0) then
      if (json_kind(doc, field) == 'S') then
        evidence_id = json_text(doc, field)
      else
        call correlation_fail(error, CORRELATION_INVALID, &
          'NOMIVELA evidence id must be a string')
        return
      end if
    else
      evidence_id = source//':'//correlation_id
    end if
    version = ''
    version_present = .false.
    node = map_field_node(doc, 1, 'version')
    if (node > 0) then
      call map_text(doc, 1, 'version', error, version)
      if (error%failed()) return
      version_present = .true.
    end if
    call map_ref_from_parts('nomivela', 'external', evidence_id, version, &
      version_present, .false., .false., result_json, error)
  end subroutine

  subroutine correlation_map_eidovela_context(record_json, profile_json, result_json, error)
    character(*), intent(in) :: record_json, profile_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: profile, issuer, identity_type, subject_id
    character(:), allocatable :: namespace, composite_id, out, value, temp
    type(json_document) :: doc
    integer :: node, subject_node
    integer(int64) :: int_value
    logical :: ok, has_namespace, subject_present, verified, has_identity_type
    logical :: has_subject_key
    result_json = ''
    call corr_required_string(profile_json, profile, ok)
    if (.not. ok) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'EIDOVELA profile must be v2 or v3')
      return
    end if
    if (.not. (same_string(profile, 'v2') .or. same_string(profile, 'v3'))) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'EIDOVELA profile must be v2 or v3')
      return
    end if
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    call map_text(doc, 1, 'issuer', error, issuer)
    if (error%failed()) return
    identity_type = ''
    has_identity_type = corr_field(doc, 1, 'identityType') > 0
    if (has_identity_type) then
      node = corr_field(doc, 1, 'identityType')
      if (json_kind(doc, node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA identityType not in frozen enum')
        return
      end if
      identity_type = json_text(doc, node)
    end if
    if (.not. (same_string(identity_type, 'interactive') .or. &
        same_string(identity_type, 'autonomous') .or. &
        same_string(identity_type, 'digitalEmployee') .or. len(identity_type) == 0)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'EIDOVELA identityType not in frozen enum')
      return
    end if
    subject_node = corr_field(doc, 1, 'subjectRef')
    has_subject_key = subject_node > 0
    subject_present = .false.
    subject_id = ''
    if (subject_node > 0) then
      if (json_kind(doc, subject_node) == 'O') then
        call map_text(doc, subject_node, 'id', error, subject_id)
        if (error%failed()) return
        subject_present = .true.
      else if (json_kind(doc, subject_node) == 'S') then
        call map_text_of_node(doc, subject_node, 'EIDOVELA subjectRef', error, subject_id)
        if (error%failed()) return
        subject_present = .true.
      else if (json_kind(doc, subject_node) == 'Z') then
        subject_present = .false.
      else
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA subjectRef must be a string or object')
        return
      end if
    end if
    namespace = ''
    has_namespace = .false.
    if (same_string(profile, 'v3')) then
      if (corr_field(doc, 1, 'tenant_id') > 0) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA v3 uses namespace, not legacy tenant_id')
        return
      end if
      call map_text(doc, 1, 'namespace', error, namespace)
      if (error%failed()) return
      has_namespace = .true.
    end if
    if (.not. subject_present) then
      node = corr_field(doc, 1, 'agentId')
      if (.not. (same_string(profile, 'v3') .and. &
          same_string(identity_type, 'autonomous') .and. node > 0 .and. &
          json_kind(doc, node) == 'S')) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA verified context requires subjectRef unless autonomous v3')
        return
      end if
    end if
    out = '{"profile":'//corr_quote(profile)//',"issuer":'//corr_quote(issuer)// &
      ',"namespace":'
    if (has_namespace) then
      out = out//corr_quote(namespace)
    else
      out = out//'null'
    end if
    if (subject_present) then
      if (has_namespace) then
        composite_id = issuer//':'//namespace//':'//subject_id
      else
        composite_id = issuer//':-:'//subject_id
      end if
      verified = .false.
      node = corr_field(doc, 1, 'verified')
      if (node > 0) then
        call map_bool(doc, 1, 'verified', error, verified)
        if (error%failed()) return
      end if
      call map_ref_from_parts('eidovela', 'principal', composite_id, profile, .true., &
        verified, .false., value, error)
      if (error%failed()) return
      out = out//',"principalRef":'//value
    end if
    call append_optional_text(doc, 'agentRef', out, error)
    if (error%failed()) return
    call append_optional_text(doc, 'agentId', out, error)
    if (error%failed()) return
    call append_optional_text(doc, 'registryClass', out, error)
    if (error%failed()) return
    call append_optional_text(doc, 'authorityRootRef', out, error)
    if (error%failed()) return
    call append_optional_text(doc, 'sponsorRef', out, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'agentClass')
    if (node > 0) then
      call map_text(doc, 1, 'agentClass', error, value)
      if (error%failed()) return
      if (.not. (same_string(value, 'twin') .or. same_string(value, 'service') .or. &
          same_string(value, 'ephemeral'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA agentClass not in frozen enum')
        return
      end if
      out = out//',"agentClass":'//corr_quote(value)
    end if
    if (has_identity_type) then
      out = out//',"identityType":'//corr_quote(identity_type)
      if (same_string(identity_type, 'autonomous') .and. has_subject_key) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA autonomous identity must not carry subjectRef')
        return
      end if
    end if
    node = corr_field(doc, 1, 'agentState')
    if (node > 0) then
      call map_text(doc, 1, 'agentState', error, value)
      if (error%failed()) return
      if (.not. (same_string(value, 'draft') .or. same_string(value, 'registered') .or. &
          same_string(value, 'approved') .or. same_string(value, 'active') .or. &
          same_string(value, 'suspended') .or. same_string(value, 'retired'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA agentState not in frozen enum')
        return
      end if
      out = out//',"agentState":'//corr_quote(value)
    end if
    node = corr_field(doc, 1, 'identityState')
    if (node > 0) then
      call map_text(doc, 1, 'identityState', error, value)
      if (error%failed()) return
      if (.not. (same_string(value, 'allocated') .or. same_string(value, 'bound') .or. &
          same_string(value, 'active') .or. same_string(value, 'suspended') .or. &
          same_string(value, 'revoked'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA identityState not in frozen enum')
        return
      end if
      out = out//',"identityState":'//corr_quote(value)
    end if
    if (corr_field(doc, 1, 'agentEpoch') > 0) then
      call map_int(doc, 1, 'agentEpoch', 1, error, int_value)
      if (error%failed()) return
      call int_to_text(int_value, temp)
      out = out//',"agentEpoch":'//trim(temp)
    end if
    if (corr_field(doc, 1, 'identityEpoch') > 0) then
      call map_int(doc, 1, 'identityEpoch', 1, error, int_value)
      if (error%failed()) return
      call int_to_text(int_value, temp)
      out = out//',"identityEpoch":'//trim(temp)
    end if
    node = corr_field(doc, 1, 'tokenable')
    if (node > 0) then
      call map_bool(doc, 1, 'tokenable', error, verified)
      if (error%failed()) return
      if (verified) then
        out = out//',"tokenable":true'
      else
        out = out//',"tokenable":false'
      end if
    end if
    node = corr_field(doc, 1, 'instance')
    if (node > 0) then
      call map_eidovela_instance(doc, node, error, value)
      if (error%failed()) return
      out = out//',"instance":'//value
    end if
    if (same_string(profile, 'v2') .and. corr_field(doc, 1, 'tenant_id') > 0) then
      node = corr_field(doc, 1, 'tenant_id')
      if (json_kind(doc, node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA raw tenant_id invalid')
        return
      end if
      value = json_text(doc, node)
      if (correlation_whitespace_only(value)) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'EIDOVELA raw tenant_id invalid')
        return
      end if
      out = out//',"rawTenantClaim":'//corr_quote(value)
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'EIDOVELA context serialization failed')
  end subroutine

  subroutine int_to_text(value, buffer)
    integer(int64), intent(in) :: value
    character(32), intent(out) :: buffer
    write(buffer, '(i0)') value
  end subroutine

  subroutine append_optional_text(doc, key, out, error)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: key
    character(:), allocatable, intent(inout) :: out
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: value
    if (corr_field(doc, 1, key) == 0) return
    call map_text(doc, 1, key, error, value)
    if (error%failed()) return
    out = out//','//corr_quote(key)//':'//corr_quote(value)
  end subroutine

  subroutine map_eidovela_instance(doc, node, error, out_json)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(sdk_error), intent(inout) :: error
    character(:), allocatable, intent(out) :: out_json
    character(:), allocatable :: value, out
    character(len=32) :: buffer
    integer(int64) :: int_value
    logical :: ok, bool_value
    out_json = ''
    if (json_kind(doc, node) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'EIDOVELA instance must be an object')
      return
    end if
    out = '{"instanceId":'
    call map_text(doc, node, 'instanceId', error, value)
    if (error%failed()) return
    out = out//corr_quote(value)//',"agentId":'
    call map_text(doc, node, 'agentId', error, value)
    if (error%failed()) return
    out = out//corr_quote(value)//',"state":'
    call map_text(doc, node, 'state', error, value)
    if (error%failed()) return
    if (.not. (same_string(value, 'pending') .or. same_string(value, 'active') .or. &
        same_string(value, 'quarantined') .or. same_string(value, 'terminated') .or. &
        same_string(value, 'expired'))) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'EIDOVELA instance state not in frozen enum')
      return
    end if
    out = out//corr_quote(value)//',"generation":'
    call map_int(doc, node, 'generation', 1, error, int_value)
    if (error%failed()) return
    call int_to_text(int_value, buffer)
    out = out//trim(buffer)//',"tokenable":'
    call map_bool(doc, node, 'tokenable', error, bool_value)
    if (error%failed()) return
    if (bool_value) then
      out = out//'true'
    else
      out = out//'false'
    end if
    call append_instance_optional(doc, node, 'namespace', out, error)
    if (error%failed()) return
    call append_instance_optional(doc, node, 'workloadRegistrationId', out, error)
    if (error%failed()) return
    call append_instance_optional(doc, node, 'workloadId', out, error)
    if (error%failed()) return
    call append_instance_optional(doc, node, 'artifactDigest', out, error)
    if (error%failed()) return
    call append_instance_optional(doc, node, 'attestationRef', out, error)
    if (error%failed()) return
    call append_instance_optional(doc, node, 'leaseExpiresAt', out, error)
    if (error%failed()) return
    out = out//'}'
    out_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'EIDOVELA instance serialization failed')
  end subroutine

  subroutine append_instance_optional(doc, node, key, out, error)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    character(:), allocatable, intent(inout) :: out
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: value
    if (corr_field(doc, node, key) == 0) return
    call map_text(doc, node, key, error, value)
    if (error%failed()) return
    out = out//','//corr_quote(key)//':'//corr_quote(value)
  end subroutine
end module praxo_correlation_mapping_products
