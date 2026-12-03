module kelivela_test_support
  use praxo_types, only: sdk_error
  use praxo_kelivela, only: kelivela_response
  implicit none
  character(:), allocatable :: create_method, create_url, create_auth
  character(:), allocatable :: create_key, create_body
  character(:), allocatable :: operation_key, close_key
  character(:), allocatable :: stored_base64
  integer :: transport_calls = 0
  integer :: forced_status = 0
  character(:), allocatable :: forced_body
  logical :: sandbox_closed = .false.
contains
  subroutine fake_transport(method, url, authorization, idempotency_key, body, &
      response, error)
    character(*), intent(in) :: method, url, authorization, idempotency_key
    character(*), intent(in) :: body
    type(kelivela_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: path
    integer :: question
    transport_calls = transport_calls + 1
    error%code = ''
    response%status = 200
    response%body = '{}'
    path = url
    question = index(path, '?')
    if (question > 0) path = path(:question - 1)
    if (forced_status /= 0) then
      response%status = forced_status
      response%body = forced_body
      return
    end if
    if (method == 'POST' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes') then
      create_method = method
      create_url = url
      create_auth = authorization
      create_key = idempotency_key
      create_body = body
      response%status = 201
      response%body = '{"id":"sbx-1","state":"creating"}'
      return
    end if
    if (method == 'GET' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1') then
      if (sandbox_closed) then
        response%body = '{"id":"sbx-1","state":"closed"}'
      else
        response%body = '{"id":"sbx-1","state":"ready"}'
      end if
      return
    end if
    if (method == 'POST' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-3/attach') then
      response%body = '{"id":"sbx-3","state":"ready"}'
      return
    end if
    if (method == 'PUT' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files') then
      stored_base64 = extract_field(body, 'contentBase64')
      response%body = '{"path":"notes.txt","name":"notes.txt","version":"1"}'
      return
    end if
    if (method == 'GET' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files') then
      response%body = '{"path":"notes.txt","contentBase64":"'// &
        stored_base64//'"}'
      return
    end if
    if (method == 'DELETE' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files') then
      stored_base64 = ''
      response%status = 204
      response%body = ''
      return
    end if
    if (method == 'GET' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/entries') then
      response%body = '{"entries":[{"path":"notes.txt","name":"notes.txt"}]}'
      return
    end if
    if (method == 'POST' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/operations') then
      operation_key = idempotency_key
      response%status = 201
      response%body = '{"id":"op-1","state":"queued"}'
      return
    end if
    if (method == 'GET' .and. &
        path == 'https://kelivela.test/sandbox/v1/operations/op-1') then
      response%body = '{"id":"op-1","state":"succeeded","exitCode":0,'// &
        '"stdout":"ok","stderr":""}'
      return
    end if
    if (method == 'POST' .and. &
        path == 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/close') then
      close_key = idempotency_key
      sandbox_closed = .true.
      response%body = '{"id":"sbx-1","state":"closing"}'
      return
    end if
    response%status = 404
    response%body = '{"error":{"code":"NOT_FOUND"}}'
  end subroutine

  function extract_field(text, name) result(value)
    character(*), intent(in) :: text, name
    character(:), allocatable :: value
    integer :: start, stop
    start = index(text, '"'//name//'":"')
    value = ''
    if (start == 0) return
    start = start + len(name) + 4
    stop = index(text(start:), '"')
    if (stop == 0) return
    value = text(start:start + stop - 2)
  end function
end module

program kelivela_tests
  use praxo_types, only: sdk_error, tool_spec
  use praxo_json
  use praxo_kelivela
  use kelivela_test_support
  implicit none
  type(kelivela_config) :: config
  type(kelivela_session) :: session
  type(kelivela_session) :: attached
  type(tool_spec), allocatable :: specs(:)
  type(sdk_error) :: error
  type(json_document) :: document
  character(:), allocatable :: output
  integer :: checks = 0, failures = 0, before
  integer :: capabilities
  integer, allocatable :: children(:)

  config = kelivela_config_create('https://kelivela.test', 'token', &
    'reference', '1')
  config%transport => fake_transport
  call kelivela_open(config, 'create-1', session, error)
  call check(.not. error%failed(), 'open')
  call check(session%id == 'sbx-1', 'session id')
  call check(create_method == 'POST', 'create method')
  call check(create_url == 'https://kelivela.test/sandbox/v1/sandboxes', &
    'create url')
  call check(create_auth == 'Bearer token', 'authorization')
  call check(create_key == 'create-1', 'create key')
  call parse_json(create_body, document, error)
  call check(.not. error%failed(), 'create body json')
  call check(json_text(document, json_get(document, 1, 'templateId')) == &
    'reference', 'template')
  capabilities = json_get(document, 1, 'capabilities')
  children = json_children(document, capabilities)
  call check(size(children) == 3, 'capabilities')
  call check(json_text(document, json_get(document, &
    json_get(document, 1, 'requirements'), 'network')) == 'deny', 'network')

  call kelivela_tool_specs(specs)
  call check(size(specs) == 5, 'tool specs')

  call kelivela_invoke(session, 'fs.write', &
    '{"path":"notes.txt","content":"hello"}', output, error)
  call check(.not. error%failed(), 'write')
  call parse_json(output, document, error)
  call check(json_text(document, json_get(document, 1, 'version')) == '1', 'write result')
  call kelivela_invoke(session, 'fs.read', '{"path":"notes.txt"}', output, error)
  call check(.not. error%failed(), 'read')
  call parse_json(output, document, error)
  call check(json_text(document, json_get(document, 1, 'content')) == 'hello', 'read result')
  call kelivela_invoke(session, 'fs.list', '{}', output, error)
  call check(.not. error%failed(), 'list')
  call parse_json(output, document, error)
  children = json_children(document, json_get(document, 1, 'entries'))
  call check(size(children) == 1, 'list result')
  call kelivela_invoke(session, 'fs.execute', &
    '{"command":["echo","ok"]}', output, error)
  call check(.not. error%failed(), 'execute')
  call parse_json(output, document, error)
  call check(json_text(document, json_get(document, 1, 'stdout')) == 'ok', 'execute result')
  call kelivela_invoke(session, 'fs.delete', '{"path":"notes.txt"}', output, error)
  call check(.not. error%failed(), 'delete')
  call parse_json(output, document, error)
  call check(json_text(document, json_get(document, 1, 'status')) == 'deleted', 'delete result')
  call check(len(stored_base64) == 0, 'delete effect')
  call check(len(operation_key) > 0, 'operation key')

  call kelivela_close(session, output, error)
  call check(.not. error%failed(), 'close')
  call parse_json(output, document, error)
  call check(json_text(document, json_get(document, 1, 'state')) == 'closed', 'close result')
  call check(len(close_key) > 0, 'close key')

  call kelivela_attach(config, 'sbx-3', attached, error)
  call check(.not. error%failed(), 'attach')
  call check(attached%id == 'sbx-3', 'attach id')

  forced_status = 403
  forced_body = '{"error":{"code":"PERMISSION_DENIED","message":"denied"}}'
  call kelivela_open(config, 'key', session, error)
  call check(error%code == 'KELIVELA_PERMISSION_DENIED', 'denied error')
  forced_status = 0

  before = transport_calls
  config%endpoint = 'http://example.com'
  call kelivela_open(config, 'key', session, error)
  call check(error%code == 'KELIVELA_INVALID_CONFIG', 'invalid config')
  call check(transport_calls == before, 'invalid config no transport')
  config%endpoint = 'https://kelivela.test'

  sandbox_closed = .false.
  config%cleanup = 'detach'
  call kelivela_open(config, 'create-2', session, error)
  call check(.not. error%failed(), 'detach open')
  before = transport_calls
  call kelivela_close(session, output, error)
  call check(transport_calls == before, 'detach does not close')

  if (failures == 0) then
    write(*, '(a)') 'Fortran KELIVELA adapter tests passed'
  else
    write(*, '(a,i0,a,i0,a)') 'Fortran KELIVELA adapter tests failed: ', &
      failures, ' of ', checks, ' checks'
    stop 1
  end if
contains
  subroutine check(condition, message)
    logical, intent(in) :: condition
    character(*), intent(in) :: message
    checks = checks + 1
    if (.not. condition) then
      failures = failures + 1
      write(*, '(a)') 'FAIL '//message
    end if
  end subroutine
end program
