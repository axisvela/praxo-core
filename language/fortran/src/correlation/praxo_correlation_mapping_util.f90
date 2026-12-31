module praxo_correlation_mapping_util
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_profile, only: correlation_validate_ref_typed
  implicit none
  private
  public :: map_record_object, map_text, map_int, map_bool, map_snake_camel
  public :: map_fetch_fallback, map_node_canonical, map_ref_from_parts
  public :: map_text_of_node, map_text_by_key, map_field_node
  public :: map_product_core_type, MAP_MAX_RECORDS
  integer, parameter :: MAP_MAX_RECORDS = 64
contains
  subroutine map_record_object(record_json, doc, error)
    character(*), intent(in) :: record_json
    type(json_document), intent(out) :: doc
    type(sdk_error), intent(inout) :: error
    call corr_parse_value(record_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'record must be an object')
    end if
  end subroutine

  subroutine map_text(doc, node, key, error, output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    type(sdk_error), intent(inout) :: error
    character(:), allocatable, intent(out) :: output
    integer :: field
    output = ''
    field = corr_field(doc, node, key)
    if (field == 0 .or. json_kind(doc, field) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        key//' must be a non-empty trimmed string')
      return
    end if
    call map_text_of_node(doc, field, key, error, output)
  end subroutine

  subroutine map_text_of_node(doc, field, label, error, output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: field
    character(*), intent(in) :: label
    type(sdk_error), intent(inout) :: error
    character(:), allocatable, intent(out) :: output
    output = ''
    if (field == 0 .or. json_kind(doc, field) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        label//' must be a non-empty trimmed string')
      return
    end if
    output = json_text(doc, field)
    if (len(output) < 1 .or. correlation_has_control(output) .or. &
        .not. correlation_trimmed(output)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        label//' must be a non-empty trimmed string')
    end if
  end subroutine

  subroutine map_text_by_key(doc, node, key, error, output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    type(sdk_error), intent(inout) :: error
    character(:), allocatable, intent(out) :: output
    output = ''
    if (len(key) == 0) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'value must be a non-empty trimmed string')
      return
    end if
    call map_text(doc, node, key, error, output)
  end subroutine

  subroutine map_int(doc, node, key, minimum, error, output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    integer, intent(in) :: minimum
    type(sdk_error), intent(inout) :: error
    integer(int64), intent(out) :: output
    integer :: field
    logical :: ok
    output = 0_int64
    field = corr_field(doc, node, key)
    if (field == 0) then
      call correlation_fail(error, CORRELATION_INVALID, key//' must be an integer')
      return
    end if
    call corr_json_int(doc, field, output, ok)
    if (.not. ok .or. output < int(minimum, int64)) then
      call correlation_fail(error, CORRELATION_INVALID, key//' must be an integer')
    end if
  end subroutine

  subroutine map_bool(doc, node, key, error, output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    type(sdk_error), intent(inout) :: error
    logical, intent(out) :: output
    integer :: field
    logical :: ok
    output = .false.
    field = corr_field(doc, node, key)
    if (field == 0) then
      call correlation_fail(error, CORRELATION_INVALID, key//' must be boolean')
      return
    end if
    call corr_bool(doc, field, output, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      key//' must be boolean')
  end subroutine

  function map_node_canonical(doc, node) result(text)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable :: text
    text = corr_canonical(doc, node)
  end function

  subroutine map_snake_camel(doc, node, snake, camel, error, found, key, field)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: snake, camel
    type(sdk_error), intent(inout) :: error
    logical, intent(out) :: found
    character(:), allocatable, intent(out) :: key
    integer, intent(out) :: field
    integer :: snake_field, camel_field
    logical :: snake_present, camel_present
    snake_field = corr_field(doc, node, snake)
    camel_field = corr_field(doc, node, camel)
    snake_present = snake_field > 0
    camel_present = camel_field > 0
    found = .false.
    key = ''
    field = 0
    if (snake_present .and. camel_present) then
      if (.not. same_string(corr_canonical(doc, snake_field), &
          corr_canonical(doc, camel_field))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'conflicting '//snake//'/'//camel//' fields')
        return
      end if
    end if
    if (snake_present) then
      found = .true.
      key = snake
      field = snake_field
    else if (camel_present) then
      found = .true.
      key = camel
      field = camel_field
    end if
  end subroutine

  integer function map_fetch_fallback(doc, node, primary, fallback) result(field)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: primary, fallback
    field = corr_field(doc, node, primary)
    if (field > 0) return
    field = corr_field(doc, node, fallback)
  end function

  integer function map_field_node(doc, node, key) result(field)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    field = corr_field(doc, node, key)
  end function

  subroutine map_product_core_type(product, kind, core_type, error)
    character(*), intent(in) :: product, kind
    character(:), allocatable, intent(out) :: core_type
    type(sdk_error), intent(inout) :: error
    core_type = ''
    select case (product)
    case ('nomivela')
      if (kind == 'registryAgent') then
        core_type = 'registryAgent'
      else if (kind == 'namespace') then
        core_type = 'namespace'
      else if (kind == 'instance') then
        core_type = 'instance'
      else if (kind == 'evidence') then
        core_type = 'external'
      end if
    case ('eidovela')
      if (kind == 'verifiedContext') core_type = 'principal'
    case ('symbivela')
      if (same_string(kind, 'approval')) then
        core_type = 'approval'
      else if (same_string(kind, 'humanDecision')) then
        core_type = 'humanDecision'
      end if
    case ('rheovela')
      if (same_string(kind, 'process')) then
        core_type = 'process'
      else if (same_string(kind, 'event')) then
        core_type = 'event'
      end if
    case ('aegivela')
      if (same_string(kind, 'policyEvaluation')) then
        core_type = 'policyEvaluation'
      else if (same_string(kind, 'policyDecision')) then
        core_type = 'policyDecision'
      else if (same_string(kind, 'approval')) then
        core_type = 'approval'
      else if (same_string(kind, 'grant')) then
        core_type = 'grant'
      else if (same_string(kind, 'evidence')) then
        core_type = 'external'
      end if
    case ('harmovela')
      if (same_string(kind, 'envelope')) then
        core_type = 'correlation'
      else if (same_string(kind, 'event')) then
        core_type = 'event'
      end if
    case ('kelivela')
      if (same_string(kind, 'sandbox')) then
        core_type = 'sandbox'
      else if (same_string(kind, 'operation')) then
        core_type = 'operation'
      end if
    case ('ontovela')
      if (same_string(kind, 'twin')) then
        core_type = 'twin'
      else if (same_string(kind, 'assertion')) then
        core_type = 'assertion'
      else if (same_string(kind, 'snapshot')) then
        core_type = 'snapshot'
      else if (same_string(kind, 'effect')) then
        core_type = 'effect'
      else if (same_string(kind, 'receipt')) then
        core_type = 'receipt'
      end if
    case default
      call correlation_fail(error, CORRELATION_INVALID, &
        'unknown product: '//product)
      return
    end select
    if (len(core_type) == 0) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'unknown '//product//' mapping kind: '//kind)
    end if
  end subroutine

  subroutine map_ref_from_parts(source, core_type, identifier, version, present_version, &
      verified_value, trusted, result_json, error)
    character(*), intent(in) :: source, core_type, identifier
    character(*), intent(in) :: version
    logical, intent(in) :: present_version, verified_value, trusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: ref_json
    result_json = ''
    ref_json = '{"source":'//corr_quote(source)//',"type":'// &
      corr_quote(core_type)//',"id":'//corr_quote(identifier)
    if (present_version) ref_json = ref_json//',"version":'//corr_quote(version)
    if (trusted .and. verified_value) then
      ref_json = ref_json//',"verified":true}'
    else
      ref_json = ref_json//',"verified":false}'
    end if
    call correlation_validate_ref_typed(ref_json, core_type, .not. trusted, &
      result_json, error)
  end subroutine
end module praxo_correlation_mapping_util
