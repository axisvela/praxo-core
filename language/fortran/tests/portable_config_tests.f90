program portable_config_tests
  use praxo_portable
  implicit none
  character(:), allocatable :: valid, extension_config
  type(praxo_portable_config) :: config
  type(praxo_portable_report) :: report
  integer :: status

  valid = '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}'
  status = praxo_portable_load(valid, config, report)
  call check(status == PRAXO_PORTABLE_OK, 'valid status')
  call check(trim(config%model_id) == 'openai:gpt-5', 'model id')
  call check(trim(config%log_level) == 'info', 'log level')
  call check(trim(config%profile_mode) == 'react', 'profile mode')
  call check(praxo_portable_allows_tool(config, 'catalog.lookup'), 'allows declared tool')
  call check(.not. praxo_portable_allows_tool(config, 'catalog.delete'), 'denies undeclared tool')

  extension_config = '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}'
  status = praxo_portable_validate(extension_config, report, accepts_demo)
  call check(status == PRAXO_PORTABLE_OK, 'extension accepted when known')
  call expect(extension_config, PRAXO_PORTABLE_INVALID_SEMANTICS, 'INVALID_SEMANTICS')

  call expect('{"localId":"a"}x', PRAXO_PORTABLE_INVALID_JSON, 'INVALID_JSON')
  call expect('{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}', &
    PRAXO_PORTABLE_INVALID_JSON, 'INVALID_JSON')
  call expect('{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}', &
    PRAXO_PORTABLE_INVALID_SCHEMA, 'INVALID_SCHEMA')
  call expect('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}', &
    PRAXO_PORTABLE_INVALID_SCHEMA, 'INVALID_SCHEMA')
  call expect('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}', &
    PRAXO_PORTABLE_INVALID_SCHEMA, 'INVALID_SCHEMA')
  call expect('{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}', &
    PRAXO_PORTABLE_INVALID_SEMANTICS, 'INVALID_SEMANTICS')
  call expect('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}', &
    PRAXO_PORTABLE_INVALID_SCHEMA, 'INVALID_SCHEMA', accepts_demo)

  print '(a)', 'Fortran portable config tests passed'
contains
  logical function accepts_demo(identifier) result(known)
    character(*), intent(in) :: identifier
    known = trim(identifier) == 'acme.demo.v1'
  end function

  subroutine check(condition, label)
    logical, intent(in) :: condition
    character(*), intent(in) :: label
    if (.not. condition) then
      write (*, '(a)') 'FAILED: ' // label
      error stop 1
    end if
  end subroutine

  subroutine expect(text, expected, code, known)
    character(*), intent(in) :: text, code
    integer, intent(in) :: expected
    procedure(praxo_extension_known), optional :: known
    type(praxo_portable_report) :: report
    integer :: got
    if (present(known)) then
      got = praxo_portable_validate(text, report, known)
    else
      got = praxo_portable_validate(text, report)
    end if
    call check(got == expected, 'status ' // trim(code))
    call check(trim(report%code) == code, 'code ' // trim(report%code))
  end subroutine
end program
