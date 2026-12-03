module praxo_kelivela_ops
  use praxo_types, only: sdk_error, string_value
  use praxo_json, only: json_document, parse_json, encode_json, json_get, json_text
  use praxo_kelivela_types
  implicit none
  private
  public :: kelivela_open, kelivela_attach, kelivela_read, kelivela_write
  public :: kelivela_list, kelivela_delete, kelivela_execute, kelivela_close
contains
  subroutine kelivela_open(config, idempotency_key, session, error)
    type(kelivela_config), intent(in) :: config
    character(*), intent(in) :: idempotency_key
    type(kelivela_session), intent(out) :: session
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: body, created, sandbox, sandbox_id, capabilities
    type(json_document) :: document
    type(sdk_error) :: parse_error
    integer :: i
    error%code = ''
    call kelivela_validate_config(config, error)
    if (error%failed()) return
    if (len_trim(idempotency_key) == 0) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
        'kelivela: idempotency key is required')
      return
    end if
    capabilities = ''
    if (allocated(config%capabilities)) then
      do i = 1, size(config%capabilities)
        if (i > 1) capabilities = capabilities//','
        capabilities = capabilities//kelivela_quote(config%capabilities(i))
      end do
    end if
    body = '{"templateId":'//kelivela_quote(string_value(config%template_id))// &
      ',"templateVersion":'//kelivela_quote(string_value(config%template_version))// &
      ',"ttlSeconds":'//kelivela_integer_text(config%ttl_seconds)// &
      ',"capabilities":['//capabilities//'],"requirements":{"network":'// &
      kelivela_quote(string_value(config%network))//',"isolation":'// &
      kelivela_quote(string_value(config%isolation))//'}}'
    call kelivela_request(config, 'POST', '/sandboxes', body=body, &
      key=idempotency_key, output=created, error=error)
    if (error%failed()) return
    call parse_json(created, document, parse_error)
    if (parse_error%failed()) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: invalid response')
      return
    end if
    sandbox_id = json_text(document, json_get(document, 1, 'id'))
    if (len_trim(sandbox_id) == 0) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: create response has no sandbox id')
      return
    end if
    call kelivela_wait_sandbox(config, sandbox_id, 30000, .false., sandbox, error)
    if (error%failed()) return
    call parse_json(sandbox, document, parse_error)
    if (parse_error%failed()) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: invalid response')
      return
    end if
    if (json_text(document, json_get(document, 1, 'state')) /= 'ready') then
      call kelivela_set_error(error, 'KELIVELA_UNAVAILABLE', &
        'kelivela: sandbox is not ready')
      return
    end if
    session%config = config
    session%id = sandbox_id
    session%sandbox = sandbox
  end subroutine

  subroutine kelivela_attach(config, sandbox_id, session, error)
    type(kelivela_config), intent(in) :: config
    character(*), intent(in) :: sandbox_id
    type(kelivela_session), intent(out) :: session
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: sandbox, identifier
    type(json_document) :: document
    type(sdk_error) :: parse_error
    error%code = ''
    call kelivela_validate_config(config, error)
    if (error%failed()) return
    if (len_trim(sandbox_id) == 0) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
        'kelivela: sandbox id is required')
      return
    end if
    call kelivela_request(config, 'POST', &
      '/sandboxes/'//kelivela_url_encode(sandbox_id)//'/attach', &
      output=sandbox, error=error)
    if (error%failed()) return
    call parse_json(sandbox, document, parse_error)
    if (parse_error%failed()) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: invalid response')
      return
    end if
    identifier = json_text(document, json_get(document, 1, 'id'))
    if (len_trim(identifier) == 0) identifier = sandbox_id
    session%config = config
    session%id = identifier
    session%sandbox = sandbox
  end subroutine

  subroutine kelivela_read(session, path, output, error)
    type(kelivela_session), intent(in) :: session
    character(*), intent(in) :: path
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: body, encoded
    type(json_document) :: document
    type(sdk_error) :: parse_error
    call kelivela_request(session%config, 'GET', &
      '/sandboxes/'//kelivela_url_encode(session%id)//'/files', &
      query_key='path', query_value=path, output=body, error=error)
    if (error%failed()) return
    call parse_json(body, document, parse_error)
    if (parse_error%failed()) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: invalid response')
      return
    end if
    if (json_get(document, 1, 'contentBase64') == 0) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: read response has no content')
      return
    end if
    encoded = json_text(document, json_get(document, 1, 'contentBase64'))
    output = kelivela_base64_decode(encoded)
  end subroutine

  subroutine kelivela_write(session, path, content, output, error)
    type(kelivela_session), intent(in) :: session
    character(*), intent(in) :: path, content
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: body
    body = '{"contentBase64":'//kelivela_quote(kelivela_base64_encode(content))//'}'
    call kelivela_request(session%config, 'PUT', &
      '/sandboxes/'//kelivela_url_encode(session%id)//'/files', body=body, &
      query_key='path', query_value=path, output=output, error=error)
  end subroutine

  subroutine kelivela_list(session, path, output, error)
    type(kelivela_session), intent(in) :: session
    character(*), intent(in) :: path
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: body
    type(json_document) :: document
    type(sdk_error) :: parse_error
    integer :: node
    call kelivela_request(session%config, 'GET', &
      '/sandboxes/'//kelivela_url_encode(session%id)//'/entries', &
      query_key='path', query_value=path, output=body, error=error)
    if (error%failed()) return
    call parse_json(body, document, parse_error)
    if (parse_error%failed()) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: invalid response')
      return
    end if
    node = json_get(document, 1, 'entries')
    if (node == 0) then
      output = '[]'
    else
      output = encode_json(document, node, error)
    end if
  end subroutine

  subroutine kelivela_delete(session, path, recursive, error)
    type(kelivela_session), intent(in) :: session
    character(*), intent(in) :: path
    logical, intent(in) :: recursive
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: body, target
    target = '/sandboxes/'//kelivela_url_encode(session%id)//'/files?path='// &
      kelivela_url_encode(path)
    if (recursive) target = target//'&recursive=true'
    call kelivela_request(session%config, 'DELETE', target, output=body, error=error)
  end subroutine

  subroutine kelivela_execute(session, argv, argc, cwd, timeout_ms, output, error)
    type(kelivela_session), intent(in) :: session
    character(*), intent(in) :: argv(:)
    integer, intent(in) :: argc
    character(*), intent(in) :: cwd
    integer, intent(in) :: timeout_ms
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: body, values, operation, operation_id
    type(json_document) :: document
    type(sdk_error) :: parse_error, parse_operation
    integer :: i
    error%code = ''
    if (argc <= 0) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
        'kelivela: argv is required')
      return
    end if
    values = ''
    do i = 1, argc
      if (i > 1) values = values//','
      values = values//kelivela_quote(argv(i))
    end do
    body = '{"kind":"command","argv":['//values//'],"timeoutMs":'// &
      kelivela_integer_text(timeout_ms)
    if (len_trim(cwd) > 0) body = body//',"dir":'//kelivela_quote(cwd)
    body = body//'}'
    call kelivela_request(session%config, 'POST', &
      '/sandboxes/'//kelivela_url_encode(session%id)//'/operations', body=body, &
      key=kelivela_next_key(), output=operation, error=error)
    if (error%failed()) return
    call parse_json(operation, document, parse_operation)
    if (parse_operation%failed()) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: invalid response')
      return
    end if
    operation_id = json_text(document, json_get(document, 1, 'id'))
    if (len_trim(operation_id) == 0) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: submit response has no operation id')
      return
    end if
    call kelivela_wait_operation(session%config, operation_id, &
      timeout_ms + 5000, output, error)
    if (error%failed()) return
    call parse_json(output, document, parse_error)
    if (parse_error%failed()) then
      call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
        'kelivela: invalid response')
      return
    end if
    if (json_text(document, json_get(document, 1, 'state')) /= 'succeeded') then
      call kelivela_set_error(error, 'KELIVELA_OPERATION_FAILED', &
        'kelivela: operation did not succeed')
    end if
  end subroutine

  subroutine kelivela_close(session, output, error)
    type(kelivela_session), intent(in) :: session
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: response
    error%code = ''
    if (string_value(session%config%cleanup) == 'detach') then
      output = session%sandbox
      return
    end if
    call kelivela_request(session%config, 'POST', &
      '/sandboxes/'//kelivela_url_encode(session%id)//'/close', &
      key=kelivela_next_key(), output=response, error=error)
    if (error%failed()) return
    call kelivela_wait_sandbox(session%config, session%id, 30000, .true., &
      output, error)
  end subroutine
end module
