module praxo_kelivela_types
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, string_value
  use praxo_json, only: json_document, parse_json, json_get, json_text
  implicit none
  private
  public :: kelivela_response, kelivela_transport, kelivela_config, kelivela_session
  public :: kelivela_config_create, kelivela_validate_config, kelivela_request
  public :: kelivela_wait_sandbox, kelivela_wait_operation
  public :: kelivela_quote, kelivela_url_encode
  public :: kelivela_base64_encode, kelivela_base64_decode
  public :: kelivela_next_key, kelivela_integer_text, kelivela_set_error

  type :: kelivela_response
    integer :: status = 0
    character(:), allocatable :: body
  end type

  abstract interface
    subroutine kelivela_transport(method, url, authorization, idempotency_key, &
        body, response, error)
      import kelivela_response, sdk_error
      character(*), intent(in) :: method, url, authorization, idempotency_key
      character(*), intent(in) :: body
      type(kelivela_response), intent(out) :: response
      type(sdk_error), intent(out) :: error
    end subroutine
  end interface

  type :: kelivela_config
    character(:), allocatable :: endpoint
    character(:), allocatable :: token
    character(:), allocatable :: template_id
    character(:), allocatable :: template_version
    integer :: ttl_seconds = 60
    character(:), allocatable :: capabilities(:)
    character(:), allocatable :: network
    character(:), allocatable :: isolation
    character(:), allocatable :: cleanup
    procedure(kelivela_transport), pointer, nopass :: transport => null()
  end type

  type :: kelivela_session
    type(kelivela_config) :: config
    character(:), allocatable :: id
    character(:), allocatable :: sandbox
  end type

  integer :: key_counter = 0
contains
  function kelivela_config_create(endpoint, token, template_id, template_version) &
      result(config)
    character(*), intent(in) :: endpoint, token, template_id, template_version
    type(kelivela_config) :: config
    config%endpoint = endpoint
    config%token = token
    config%template_id = template_id
    config%template_version = template_version
    config%ttl_seconds = 60
    allocate(character(len=16) :: config%capabilities(3))
    config%capabilities(1) = 'files.read'
    config%capabilities(2) = 'files.write'
    config%capabilities(3) = 'commands.execute'
    config%network = 'deny'
    config%isolation = 'none'
    config%cleanup = 'destroy'
  end function

  subroutine kelivela_set_error(error, code, message)
    type(sdk_error), intent(out) :: error
    character(*), intent(in) :: code, message
    error%code = code
    if (len(message) < 0) error%code = message
  end subroutine

  function trim_trailing(text) result(output)
    character(*), intent(in) :: text
    character(:), allocatable :: output
    integer :: last
    last = len_trim(text)
    do while (last > 0)
      if (text(last:last) /= '/') exit
      last = last - 1
    end do
    output = text(:last)
  end function

  function endpoint_host(endpoint) result(host)
    character(*), intent(in) :: endpoint
    character(:), allocatable :: host
    integer :: start, finish
    start = index(endpoint, '://') + 3
    if (start <= 3 .or. start > len(endpoint)) then
      host = ''
      return
    end if
    if (endpoint(start:start) == '[') then
      finish = index(endpoint(start:), ']')
      if (finish == 0) then
        host = ''
      else
        host = endpoint(start:start + finish - 1)
      end if
      return
    end if
    finish = start
    do while (finish <= len(endpoint))
      if (endpoint(finish:finish) == ':' .or. endpoint(finish:finish) == '/' .or. &
          endpoint(finish:finish) == '?' .or. endpoint(finish:finish) == '#') exit
      finish = finish + 1
    end do
    host = endpoint(start:finish - 1)
  end function

  subroutine kelivela_validate_config(config, error)
    type(kelivela_config), intent(in) :: config
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: host, endpoint, cleanup
    logical :: loopback
    integer :: i, code
    error%code = ''
    endpoint = string_value(config%endpoint)
    cleanup = string_value(config%cleanup)
    if (index(endpoint, 'https://') == 1) then
      continue
    else if (index(endpoint, 'http://') == 1) then
      host = endpoint_host(endpoint)
      loopback = host == 'localhost' .or. host == '::1' .or. host == '[::1]'
      if (.not. loopback .and. index(host, '127.') == 1) then
        loopback = .true.
        do i = 1, len(host)
          code = iachar(host(i:i))
          if ((code < 48 .or. code > 57) .and. code /= 46) loopback = .false.
        end do
      end if
      if (.not. loopback) then
        call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
          'kelivela: plain http is limited to loopback')
        return
      end if
    else
      call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
        'kelivela: endpoint must use https or loopback http')
      return
    end if
    if (index(endpoint, '?') > 0 .or. index(endpoint, '#') > 0) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
        'kelivela: endpoint must not contain credentials, query, or fragment')
      return
    end if
    if (len_trim(string_value(config%token)) == 0 .or. &
        len_trim(string_value(config%template_id)) == 0 .or. &
        len_trim(string_value(config%template_version)) == 0) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
        'kelivela: token, template id and version are required')
      return
    end if
    if (config%ttl_seconds <= 0 .or. config%ttl_seconds > 86400) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
        'kelivela: ttl must be within (0, 86400]')
      return
    end if
    if (cleanup /= 'destroy' .and. cleanup /= 'detach') then
      call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
        'kelivela: cleanup must be destroy or detach')
      return
    end if
    if (.not. allocated(config%capabilities)) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
        'kelivela: at least one capability is required')
      return
    end if
    if (size(config%capabilities) == 0) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_CONFIG', &
        'kelivela: at least one capability is required')
    end if
  end subroutine

  function kelivela_quote(text) result(output)
    character(*), intent(in) :: text
    character(:), allocatable :: output
    character(len=6) :: escape
    integer :: i, code
    output = '"'
    do i = 1, len(text)
      code = iachar(text(i:i))
      select case (code)
      case (34)
        output = output//'\"'
      case (92)
        output = output//'\\'
      case (8)
        output = output//'\b'
      case (12)
        output = output//'\f'
      case (10)
        output = output//'\n'
      case (13)
        output = output//'\r'
      case (9)
        output = output//'\t'
      case (0:7, 11, 14:31)
        write(escape, '(a,i4.4)') '\u', code
        output = output//escape
      case default
        output = output//text(i:i)
      end select
    end do
    output = output//'"'
  end function

  function kelivela_url_encode(text) result(output)
    character(*), intent(in) :: text
    character(:), allocatable :: output
    character(len=3) :: escape
    integer :: i, code
    output = ''
    do i = 1, len(text)
      code = iachar(text(i:i))
      if ((code >= 65 .and. code <= 90) .or. (code >= 97 .and. code <= 122) .or. &
          (code >= 48 .and. code <= 57) .or. code == 45 .or. code == 46 .or. &
          code == 95 .or. code == 126) then
        output = output//text(i:i)
      else
        write(escape, '("%",z2.2)') code
        output = output//escape
      end if
    end do
  end function

  function base64_alphabet() result(alphabet)
    character(len=64) :: alphabet
    alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  end function

  function kelivela_base64_encode(text) result(output)
    character(*), intent(in) :: text
    character(:), allocatable :: output
    character(len=64) :: alphabet
    integer :: i, n, first, second, third
    alphabet = base64_alphabet()
    output = ''
    n = len(text)
    i = 1
    do while (i <= n)
      first = iachar(text(i:i))
      second = 0
      third = 0
      if (i + 1 <= n) second = iachar(text(i + 1:i + 1))
      if (i + 2 <= n) third = iachar(text(i + 2:i + 2))
      output = output//alphabet(first / 4 + 1:first / 4 + 1)
      output = output//alphabet(mod(first, 4) * 16 + second / 16 + 1: &
        mod(first, 4) * 16 + second / 16 + 1)
      if (i + 1 <= n) then
        output = output//alphabet(mod(second, 16) * 4 + third / 64 + 1: &
          mod(second, 16) * 4 + third / 64 + 1)
      else
        output = output//'='
      end if
      if (i + 2 <= n) then
        output = output//alphabet(mod(third, 64) + 1:mod(third, 64) + 1)
      else
        output = output//'='
      end if
      i = i + 3
    end do
  end function

  function kelivela_base64_decode(text) result(output)
    character(*), intent(in) :: text
    character(:), allocatable :: output
    character(len=64) :: alphabet
    integer :: i, value, accumulator, bits, character_code
    alphabet = base64_alphabet()
    output = ''
    accumulator = 0
    bits = 0
    do i = 1, len(text)
      character_code = iachar(text(i:i))
      if (character_code == 61) cycle
      if (character_code == 32 .or. character_code == 9 .or. &
          character_code == 10 .or. character_code == 13) cycle
      value = index(alphabet, text(i:i)) - 1
      if (value < 0) then
        output = ''
        return
      end if
      accumulator = accumulator * 64 + value
      bits = bits + 6
      if (bits >= 8) then
        bits = bits - 8
        output = output//achar(mod(accumulator / (2 ** bits), 256))
        accumulator = mod(accumulator, 2 ** bits)
      end if
    end do
  end function

  function kelivela_next_key() result(key)
    character(:), allocatable :: key
    character(len=64) :: buffer
    integer(int64) :: count
    key_counter = key_counter + 1
    call system_clock(count)
    write(buffer, '(i0,"-",i0)') count, key_counter
    key = trim(buffer)
  end function

  function error_code(code) result(mapped)
    character(*), intent(in) :: code
    character(:), allocatable :: mapped
    select case (code)
    case ('')
      mapped = 'KELIVELA_HTTP'
    case ('NOT_FOUND')
      mapped = 'KELIVELA_NOT_FOUND'
    case ('PERMISSION_DENIED')
      mapped = 'KELIVELA_PERMISSION_DENIED'
    case ('DEADLINE_EXCEEDED')
      mapped = 'KELIVELA_DEADLINE_EXCEEDED'
    case ('CONFLICT')
      mapped = 'KELIVELA_CONFLICT'
    case ('UNAUTHENTICATED')
      mapped = 'KELIVELA_UNAUTHENTICATED'
    case ('INVALID_ARGUMENT')
      mapped = 'KELIVELA_INVALID_ARGUMENT'
    case default
      mapped = 'KELIVELA_ERROR'
    end select
  end function

  function kelivela_integer_text(value) result(text)
    integer, intent(in) :: value
    character(:), allocatable :: text
    character(len=32) :: buffer
    write(buffer, '(i0)') value
    text = trim(buffer)
  end function

  subroutine response_error(response, error)
    type(kelivela_response), intent(in) :: response
    type(sdk_error), intent(out) :: error
    type(json_document) :: document
    type(sdk_error) :: parse_error
    character(:), allocatable :: code, message, detail
    integer :: failure
    error%code = ''
    code = ''
    message = ''
    if (len_trim(response%body) > 0) then
      call parse_json(response%body, document, parse_error)
      if (.not. parse_error%failed()) then
        failure = json_get(document, 1, 'error')
        code = json_text(document, json_get(document, failure, 'code'))
        message = json_text(document, json_get(document, failure, 'message'))
      end if
    end if
    if (len_trim(code) == 0) then
      detail = 'kelivela: HTTP '//kelivela_integer_text(response%status)
    else
      if (len_trim(message) == 0) message = 'request failed'
      detail = 'kelivela: '//code//': '//message
    end if
    call kelivela_set_error(error, error_code(code), detail)
  end subroutine

  subroutine kelivela_request(config, method, path, body, key, query_key, &
      query_value, output, error)
    type(kelivela_config), intent(in) :: config
    character(*), intent(in) :: method, path
    character(*), intent(in), optional :: body, key, query_key, query_value
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    type(kelivela_response) :: response
    character(:), allocatable :: url, payload, idempotency
    error%code = ''
    output = ''
    if (.not. associated(config%transport)) then
      call kelivela_set_error(error, 'KELIVELA_HTTP', &
        'kelivela: inject a transport; no HTTP client is bundled')
      return
    end if
    url = trim_trailing(string_value(config%endpoint))//'/sandbox/v1'//path
    if (present(query_key)) then
      if (present(query_value)) then
        url = url//'?'//kelivela_url_encode(query_key)//'='// &
          kelivela_url_encode(query_value)
      end if
    end if
    payload = ''
    if (present(body)) payload = body
    idempotency = ''
    if (present(key)) idempotency = key
    call config%transport(method, url, 'Bearer '//string_value(config%token), &
      idempotency, payload, response, error)
    if (error%failed()) return
    if (response%status < 200 .or. response%status >= 300) then
      call response_error(response, error)
      return
    end if
    output = string_value(response%body)
  end subroutine

  subroutine sleep_ms(milliseconds)
    integer, intent(in) :: milliseconds
    integer(int64) :: start, now, rate
    call system_clock(start, rate)
    do
      call system_clock(now)
      if ((now - start) * 1000_int64 / rate >= milliseconds) exit
    end do
  end subroutine

  subroutine kelivela_wait_sandbox(config, sandbox_id, timeout_ms, closed, &
      output, error)
    type(kelivela_config), intent(in) :: config
    character(*), intent(in) :: sandbox_id
    integer, intent(in) :: timeout_ms
    logical, intent(in) :: closed
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    type(json_document) :: document
    type(sdk_error) :: parse_error
    character(:), allocatable :: state, body
    integer(int64) :: start, now, rate
    logical :: terminal
    call system_clock(start, rate)
    do
      call kelivela_request(config, 'GET', &
        '/sandboxes/'//kelivela_url_encode(sandbox_id), output=body, error=error)
      if (error%failed()) return
      call parse_json(body, document, parse_error)
      if (parse_error%failed()) then
        call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
          'kelivela: invalid response')
        return
      end if
      state = json_text(document, json_get(document, 1, 'state'))
      terminal = state == 'ready' .or. state == 'closed' .or. &
        state == 'failed' .or. state == 'cleanup_unknown'
      if (closed) terminal = state == 'closed' .or. state == 'failed' .or. &
        state == 'cleanup_unknown'
      if (terminal) then
        output = body
        return
      end if
      call system_clock(now)
      if ((now - start) * 1000_int64 / rate >= timeout_ms) then
        call kelivela_set_error(error, 'KELIVELA_TIMEOUT', &
          'kelivela: timed out waiting for sandbox')
        return
      end if
      call sleep_ms(50)
    end do
  end subroutine

  subroutine kelivela_wait_operation(config, operation_id, timeout_ms, output, error)
    type(kelivela_config), intent(in) :: config
    character(*), intent(in) :: operation_id
    integer, intent(in) :: timeout_ms
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    type(json_document) :: document
    type(sdk_error) :: parse_error
    character(:), allocatable :: state, body
    integer(int64) :: start, now, rate
    call system_clock(start, rate)
    do
      call kelivela_request(config, 'GET', &
        '/operations/'//kelivela_url_encode(operation_id), output=body, error=error)
      if (error%failed()) return
      call parse_json(body, document, parse_error)
      if (parse_error%failed()) then
        call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
          'kelivela: invalid response')
        return
      end if
      state = json_text(document, json_get(document, 1, 'state'))
      if (state == 'succeeded' .or. state == 'failed' .or. &
          state == 'canceled' .or. state == 'outcome_unknown') then
        output = body
        return
      end if
      call system_clock(now)
      if ((now - start) * 1000_int64 / rate >= timeout_ms) then
        call kelivela_set_error(error, 'KELIVELA_TIMEOUT', &
          'kelivela: timed out waiting for operation')
        return
      end if
      call sleep_ms(50)
    end do
  end subroutine
end module
