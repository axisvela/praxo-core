module correlation_vector_tests
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text, json_equal
  use praxo_contract04_json_parse, only: contract04_parse_any
  use praxo_correlation_json, only: corr_parse, corr_canonical, corr_field, corr_quote
  use praxo_correlation_types, only: CORRELATION_INVALID
  use praxo_correlation_profile, only: correlation_validate, correlation_validate_ref
  use praxo_correlation_transitions
  use praxo_correlation_refs
  use praxo_correlation_context
  use praxo_correlation_observation
  use praxo_correlation_envelope
  use praxo_correlation_mapping_products
  use praxo_correlation_mapping_records
  use praxo_correlation_mapping_world
  implicit none
  private
  public :: run_correlation_vectors, fixture_root, read_text_file
contains
  function fixture_root() result(root)
    character(:), allocatable :: root
    character(len=2048) :: env_root
    integer :: status
    env_root = ''
    call get_environment_variable('PRAXO_SPEC_ROOT', env_root, status=status)
    if (status == 0 .and. len_trim(env_root) > 0) then
      root = trim(env_root)
    else
      root = 'spec'
    end if
  end function

  function read_text_file(path) result(text)
    character(*), intent(in) :: path
    character(:), allocatable :: text
    integer :: unit, status, size_value
    open(newunit=unit, file=trim(path), status='old', access='stream', &
      form='unformatted', action='read', iostat=status)
    if (status /= 0) error stop 3
    inquire(unit=unit, size=size_value)
    allocate(character(len=size_value) :: text)
    if (size_value > 0) read(unit, iostat=status) text
    close(unit)
    if (status /= 0) error stop 3
  end function

  function child_text(doc, node, key) result(text)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    character(:), allocatable :: text
    integer :: field
    field = corr_field(doc, node, key)
    if (field == 0) then
      text = 'null'
    else
      text = corr_canonical(doc, field)
    end if
  end function

  logical function bool_field(doc, node, key) result(value)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key
    integer :: field
    value = .false.
    field = corr_field(doc, node, key)
    if (field == 0) return
    if (json_kind(doc, field) == 'T') then
      value = .true.
    else if (json_kind(doc, field) == 'F') then
      value = .false.
    end if
  end function

  subroutine dispatch(op, doc, input_node, input_text, result_text, error)
    character(*), intent(in) :: op
    type(json_document), intent(in) :: doc
    integer, intent(in) :: input_node
    character(*), intent(in) :: input_text
    character(:), allocatable, intent(out) :: result_text
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: relation, flags
    result_text = ''
    select case (op)
    case ('validate')
      call correlation_validate(child_text(doc, input_node, 'snapshot'), &
        bool_field(doc, input_node, 'untrusted'), result_text, error)
    case ('start_run')
      call correlation_start_run(child_text(doc, input_node, 'parent'), &
        child_text(doc, input_node, 'run_id'), &
        child_text(doc, input_node, 'session_id'), &
        child_text(doc, input_node, 'host'), result_text, error)
    case ('start_action')
      call correlation_start_action(child_text(doc, input_node, 'snapshot'), &
        child_text(doc, input_node, 'action_id'), result_text, error)
    case ('start_attempt')
      call correlation_start_attempt(child_text(doc, input_node, 'snapshot'), &
        child_text(doc, input_node, 'attempt_id'), result_text, error)
    case ('authorize_retry')
      call correlation_authorize_retry(input_text, result_text, error)
    case ('resume_run')
      relation = child_text(doc, input_node, 'relation')
      if (same_string(relation, 'null')) relation = '"resume-of"'
      call correlation_resume_run(child_text(doc, input_node, 'previous'), &
        child_text(doc, input_node, 'new_run_id'), &
        child_text(doc, input_node, 'checkpoint_ref'), relation, &
        child_text(doc, input_node, 'host_scope_ref'), result_text, error)
    case ('add_causal_link')
      call correlation_add_causal_link(child_text(doc, input_node, 'snapshot'), &
        child_text(doc, input_node, 'link'), &
        bool_field(doc, input_node, 'untrusted'), result_text, error)
    case ('add_domain_ref')
      call correlation_add_domain_ref(child_text(doc, input_node, 'snapshot'), &
        child_text(doc, input_node, 'ref'), &
        bool_field(doc, input_node, 'untrusted'), result_text, error)
    case ('resolve_context')
      call correlation_resolve_context(child_text(doc, input_node, 'explicit'), &
        child_text(doc, input_node, 'ambient'), &
        bool_field(doc, input_node, 'untrusted_explicit'), result_text, error)
    case ('project')
      call correlation_project(child_text(doc, input_node, 'snapshot'), &
        bool_field(doc, input_node, 'include_scope_ref'), &
        bool_field(doc, input_node, 'include_domain_refs'), result_text, error)
    case ('validate_traceparent')
      call correlation_validate_traceparent(input_text, result_text, error)
    case ('format_traceparent')
      flags = child_text(doc, input_node, 'flags')
      if (same_string(flags, 'null')) flags = '"01"'
      call correlation_format_traceparent(child_text(doc, input_node, 'trace_id'), &
        child_text(doc, input_node, 'span_id'), flags, result_text, error)
    case ('validate_tracestate')
      call correlation_validate_tracestate(input_text, result_text, error)
    case ('encode_observation')
      flags = child_text(doc, input_node, 'flags')
      if (same_string(flags, 'null')) flags = '"01"'
      call correlation_encode_observation(child_text(doc, input_node, 'trace_id'), &
        child_text(doc, input_node, 'span_id'), flags, &
        child_text(doc, input_node, 'tracestate'), &
        child_text(doc, input_node, 'traceparent'), result_text, error)
    case ('decode_observation')
      call correlation_decode_observation(input_text, result_text, error)
    case ('encode_envelope')
      call correlation_encode_envelope(child_text(doc, input_node, 'snapshot'), &
        result_text, error)
    case ('decode_envelope')
      call correlation_decode_envelope(input_text, result_text, error)
    case ('encode_worker')
      call correlation_encode_worker(child_text(doc, input_node, 'snapshot'), &
        result_text, error)
    case ('decode_worker')
      call correlation_decode_worker(child_text(doc, input_node, 'payload'), &
        result_text, error)
    case ('encode_mcp_meta')
      call correlation_encode_mcp_meta(child_text(doc, input_node, 'snapshot'), &
        result_text, error)
    case ('decode_mcp_meta')
      call correlation_decode_mcp_meta(input_text, result_text, error)
    case ('adopt_worker_context')
      call correlation_adopt_worker_context(child_text(doc, input_node, 'payload'), &
        child_text(doc, input_node, 'local_run_id'), &
        child_text(doc, input_node, 'session_id'), &
        child_text(doc, input_node, 'host_scope_ref'), result_text, error)
    case ('adopt_mcp_context')
      call correlation_adopt_mcp_context(child_text(doc, input_node, 'meta'), &
        child_text(doc, input_node, 'local_run_id'), &
        child_text(doc, input_node, 'session_id'), &
        child_text(doc, input_node, 'host_scope_ref'), result_text, error)
    case ('map_ref')
      call correlation_map_ref(child_text(doc, input_node, 'product'), &
        child_text(doc, input_node, 'kind'), child_text(doc, input_node, 'record'), &
        bool_field(doc, input_node, 'trusted'), result_text, error)
    case ('map_nomivela_evidence')
      call correlation_map_nomivela_evidence(child_text(doc, input_node, 'record'), &
        result_text, error)
    case ('map_eidovela_context')
      call correlation_map_eidovela_context(child_text(doc, input_node, 'record'), &
        child_text(doc, input_node, 'profile'), result_text, error)
    case ('map_symbivela_record')
      call correlation_map_symbivela_record(child_text(doc, input_node, 'record'), &
        result_text, error)
    case ('map_rheovela_record')
      call correlation_map_rheovela_record(child_text(doc, input_node, 'record'), &
        result_text, error)
    case ('map_aegivela_record')
      call correlation_map_aegivela_record(child_text(doc, input_node, 'record'), &
        result_text, error)
    case ('map_harmovela_envelope')
      call correlation_map_harmovela_envelope(child_text(doc, input_node, 'record'), &
        result_text, error)
    case ('map_ontovela_assertion')
      call correlation_map_ontovela_assertion(child_text(doc, input_node, 'record'), &
        result_text, error)
    case ('map_ontovela_effect')
      call correlation_map_ontovela_effect(child_text(doc, input_node, 'record'), &
        result_text, error)
    case ('map_kelivela_record')
      call correlation_map_kelivela_record(child_text(doc, input_node, 'record'), &
        result_text, error)
    case default
      call error_stop_unknown(op)
    end select
  end subroutine

  subroutine error_stop_unknown(op)
    character(*), intent(in) :: op
    write(*, '(a)') 'unknown vector op: '//op
    error stop 9
  end subroutine

  subroutine run_fixture_file(path, expected_count, checks, failures)
    character(*), intent(in) :: path
    integer, intent(in) :: expected_count
    integer, intent(inout) :: checks, failures
    type(json_document) :: doc, actual_doc
    integer, allocatable :: cases(:)
    integer :: i, case_node, input_node, expect_node, result_node
    character(:), allocatable :: text, case_id, op, input_text, result_text, expected_code
    type(sdk_error) :: error
    logical :: ok, expect_ok, actual_ok, equal, parse_ok
    text = read_text_file(path)
    call contract04_parse_any(text, doc, ok, case_id)
    if (.not. ok) error stop 4
    cases = json_children(doc, corr_field(doc, 1, 'cases'))
    if (size(cases) /= expected_count) then
      write(*, '(a,i0,a,i0)') 'vector count mismatch '//trim(path)//': ', size(cases), &
        ' expected ', expected_count
      failures = failures + 1
    end if
    do i = 1, size(cases)
      case_node = cases(i)
      case_id = json_text(doc, corr_field(doc, case_node, 'id'))
      op = json_text(doc, corr_field(doc, case_node, 'op'))
      input_node = corr_field(doc, case_node, 'input')
      input_text = corr_canonical(doc, input_node)
      expect_node = corr_field(doc, case_node, 'expect')
      result_node = corr_field(doc, expect_node, 'ok')
      expect_ok = json_kind(doc, result_node) == 'T'
      call dispatch(op, doc, input_node, input_text, result_text, error)
      checks = checks + 1
      actual_ok = .not. error%failed()
      if (actual_ok .neqv. expect_ok) then
        failures = failures + 1
        write(*, '(a)') 'FAIL '//trim(case_id)//' ok mismatch actual='// &
          merge('true ', 'false', actual_ok)//' error='//trim(error_code(error))
        cycle
      end if
      if (expect_ok) then
        result_node = corr_field(doc, case_node, 'expect')
        result_node = corr_field(doc, result_node, 'result')
        parse_ok = corr_parse(result_text, actual_doc)
        if (.not. parse_ok) then
          failures = failures + 1
          write(*, '(a)') 'FAIL '//trim(case_id)//' result not JSON: '//trim(result_text)
        else
          equal = json_equal(actual_doc, 1, doc, result_node)
          if (.not. equal) then
            failures = failures + 1
            write(*, '(a)') 'FAIL '//trim(case_id)//' expected '// &
              corr_canonical(doc, result_node)//' got '//trim(result_text)
          end if
        end if
      else
        result_node = corr_field(doc, case_node, 'expect')
        result_node = corr_field(doc, result_node, 'code')
        expected_code = json_text(doc, result_node)
        if (.not. same_string(trim(error%code), expected_code)) then
          failures = failures + 1
          write(*, '(a)') 'FAIL '//trim(case_id)//' code '//trim(error%code)// &
            ' != '//expected_code
        end if
      end if
    end do
  end subroutine

  function error_code(error) result(code)
    type(sdk_error), intent(in) :: error
    character(:), allocatable :: code
    code = ''
    if (allocated(error%code)) code = error%code
  end function

  subroutine run_correlation_vectors(checks, failures)
    integer, intent(out) :: checks, failures
    character(:), allocatable :: root, directory
    checks = 0
    failures = 0
    root = fixture_root()
    directory = root//'/contract-0.5.0'
    call run_fixture_file(directory//'/correlation.json', 19, checks, failures)
    call run_fixture_file(directory//'/propagation.json', 18, checks, failures)
    call run_fixture_file(directory//'/mapping.json', 19, checks, failures)
  end subroutine
end module correlation_vector_tests
