module correlation_cor_runner
  use praxo_types, only: sdk_error
  use praxo_json, only: json_document, json_children, json_kind, json_text, json_equal
  use praxo_contract04_json_parse, only: contract04_parse_any
  use praxo_correlation_json, only: corr_parse, corr_field, corr_canonical
  use correlation_vector_tests, only: fixture_root, read_text_file
  use correlation_cor_scenarios_a
  use correlation_cor_scenarios_b
  use correlation_cor_scenarios_c
  implicit none
  private
  public :: run_correlation_cor
contains
  subroutine run_scenario(name, input_doc, input_node, result_json)
    character(*), intent(in) :: name
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    select case (name)
    case ('concurrent_runs')
      call scenario_concurrent_runs(input_doc, input_node, result_json)
    case ('same_action')
      call scenario_same_action(input_doc, input_node, result_json)
    case ('delegation_fan_in')
      call scenario_delegation_fan_in(input_doc, input_node, result_json)
    case ('worker_retry_resume')
      call scenario_worker_retry_resume(input_doc, input_node, result_json)
    case ('human_vs_policy')
      call scenario_human_vs_policy(input_doc, input_node, result_json)
    case ('effect_unknown')
      call scenario_effect_unknown(input_doc, input_node, result_json)
    case ('otel_off')
      call scenario_otel_off(input_doc, input_node, result_json)
    case ('forged_identity')
      call scenario_forged_identity(input_doc, input_node, result_json)
    case ('duplicate_events')
      call scenario_duplicate_events(input_doc, input_node, result_json)
    case ('kelivela_cancel')
      call scenario_kelivela_cancel(input_doc, input_node, result_json)
    case ('cross_language_model')
      call scenario_cross_language_model(input_doc, input_node, result_json)
    case ('sampling_unknown')
      call scenario_sampling_unknown(input_doc, input_node, result_json)
    case ('otlp_payload')
      call scenario_otlp_payload(input_doc, input_node, result_json)
    case ('missing_context')
      call scenario_missing_context(input_doc, input_node, result_json)
    case ('identity_separation')
      call scenario_identity_separation(input_doc, input_node, result_json)
    case ('epoch_change')
      call scenario_epoch_change(input_doc, input_node, result_json)
    case ('nomivela_evidence')
      call scenario_nomivela_evidence(input_doc, input_node, result_json)
    case ('eidovela_profiles')
      call scenario_eidovela_profiles(input_doc, input_node, result_json)
    case ('ontovela_twin_agent')
      call scenario_ontovela_twin_agent(input_doc, input_node, result_json)
    case ('bitemporal_versions')
      call scenario_bitemporal_versions(input_doc, input_node, result_json)
    case ('approval_state_change')
      call scenario_approval_state_change(input_doc, input_node, result_json)
    case ('state_kind_effect')
      call scenario_state_kind_effect(input_doc, input_node, result_json)
    case ('world_ingest')
      call scenario_world_ingest(input_doc, input_node, result_json)
    case ('trace_vs_world')
      call scenario_trace_vs_world(input_doc, input_node, result_json)
    case default
      write(*, '(a)') 'unknown cor scenario: '//name
      error stop 12
    end select
  end subroutine

  subroutine run_correlation_cor(checks, failures)
    integer, intent(out) :: checks, failures
    character(:), allocatable :: text, root, case_id, scenario, result_text, code
    type(json_document) :: doc, actual_doc
    integer, allocatable :: cases(:)
    integer :: i, case_node, input_node, expect_node
    logical :: ok, equal
    checks = 0
    failures = 0
    root = fixture_root()
    text = read_text_file(root//'/contract-0.5.0/cor.json')
    call contract04_parse_any(text, doc, ok, code)
    if (.not. ok) error stop 13
    cases = json_children(doc, corr_field(doc, 1, 'cases'))
    if (size(cases) /= 24) then
      write(*, '(a,i0)') 'cor case count mismatch: ', size(cases)
      failures = failures + 1
    end if
    do i = 1, size(cases)
      case_node = cases(i)
      case_id = json_text(doc, corr_field(doc, case_node, 'id'))
      scenario = json_text(doc, corr_field(doc, case_node, 'scenario'))
      input_node = corr_field(doc, case_node, 'input')
      call run_scenario(scenario, doc, input_node, result_text)
      expect_node = corr_field(doc, case_node, 'expect')
      ok = corr_parse(result_text, actual_doc)
      checks = checks + 1
      if (.not. ok) then
        failures = failures + 1
        write(*, '(a)') 'COR FAIL '//trim(case_id)//' non-JSON result: '//trim(result_text)
        cycle
      end if
      equal = json_equal(actual_doc, 1, doc, expect_node)
      if (.not. equal) then
        failures = failures + 1
        write(*, '(a)') 'COR FAIL '//trim(case_id)//' expected '// &
          corr_canonical(doc, expect_node)//' got '//trim(result_text)
      end if
    end do
  end subroutine
end module correlation_cor_runner
