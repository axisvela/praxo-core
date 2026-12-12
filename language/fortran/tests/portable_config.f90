module praxo_portable
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, parse_json, json_get, json_children
  use praxo_json, only: json_kind, json_text
  implicit none
  private
  public :: PRAXO_PORTABLE_OK, PRAXO_PORTABLE_INVALID_JSON
  public :: PRAXO_PORTABLE_INVALID_SCHEMA, PRAXO_PORTABLE_INVALID_SEMANTICS
  public :: praxo_portable_report, praxo_portable_config, praxo_extension_known
  public :: praxo_portable_validate, praxo_portable_load, praxo_portable_allows_tool

  integer, parameter :: PRAXO_PORTABLE_OK = 0
  integer, parameter :: PRAXO_PORTABLE_INVALID_JSON = 1
  integer, parameter :: PRAXO_PORTABLE_INVALID_SCHEMA = 2
  integer, parameter :: PRAXO_PORTABLE_INVALID_SEMANTICS = 3

  type :: praxo_portable_report
    character(:), allocatable :: code
    character(:), allocatable :: path
  end type

  type :: praxo_portable_config
    character(:), allocatable :: local_id
    character(:), allocatable :: app_name
    character(:), allocatable :: app_description
    character(:), allocatable :: model_id
    character(:), allocatable :: log_level
    character(:), allocatable :: profile_mode
    character(:), allocatable :: profile_effort
    character(:), allocatable :: tools(:)
  end type

  abstract interface
    logical function praxo_extension_known(identifier) result(known)
      character(*), intent(in) :: identifier
    end function
  end interface
contains
  logical function is_space_char(c) result(space)
    character, intent(in) :: c
    space = c == ' ' .or. c == achar(9) .or. c == achar(10) .or. c == achar(13)
  end function

  logical function is_digit_char(c) result(digit)
    character, intent(in) :: c
    digit = c >= '0' .and. c <= '9'
  end function

  logical function is_alnum_char(c) result(alnum)
    character, intent(in) :: c
    alnum = is_digit_char(c) .or. (c >= 'a' .and. c <= 'z') &
      .or. (c >= 'A' .and. c <= 'Z')
  end function

  logical function token_text(text) result(ok)
    character(*), intent(in) :: text
    ok = .false.
    if (len(text) == 0) return
    ok = .not. is_space_char(text(1:1)) .and. &
      .not. is_space_char(text(len(text):len(text)))
  end function

  logical function ident_segment(segment) result(ok)
    character(*), intent(in) :: segment
    integer :: i
    ok = .false.
    if (len(segment) == 0) return
    do i = 1, len(segment)
      if (.not. is_alnum_char(segment(i:i)) .and. segment(i:i) /= '_') return
    end do
    ok = .true.
  end function

  logical function id_text(text) result(ok)
    character(*), intent(in) :: text
    integer :: n, i, version, dot, start
    ok = .false.
    n = len(text)
    if (n < 3) return
    version = -1
    do i = 1, n - 2
      if (text(i:i) == '.' .and. text(i + 1:i + 1) == 'v' .and. &
          is_digit_char(text(i + 2:i + 2))) version = i
    end do
    if (version <= 1) return
    dot = index(text, '.')
    if (dot == 0 .or. dot >= version) return
    do i = version + 2, n
      if (.not. is_digit_char(text(i:i))) return
    end do
    start = 1
    do i = 1, version
      if (i == version .or. text(i:i) == '.') then
        if (.not. ident_segment(text(start:i - 1))) return
        start = i + 1
      end if
    end do
    ok = .true.
  end function

  logical function model_text(text) result(ok)
    character(*), intent(in) :: text
    integer :: i
    ok = .false.
    if (len(text) == 0 .or. .not. is_alnum_char(text(1:1))) return
    do i = 2, len(text)
      if (.not. (is_alnum_char(text(i:i)) .or. text(i:i) == '.' .or. &
          text(i:i) == '_' .or. text(i:i) == ':' .or. text(i:i) == '/' .or. &
          text(i:i) == '-')) return
    end do
    ok = .true.
  end function

  logical function tool_text(text) result(ok)
    character(*), intent(in) :: text
    integer :: i
    ok = .false.
    if (len(text) == 0) return
    do i = 1, len(text)
      if (.not. (is_alnum_char(text(i:i)) .or. text(i:i) == '_' .or. &
          text(i:i) == '.' .or. text(i:i) == ':' .or. text(i:i) == '-')) return
    end do
    ok = .true.
  end function

  logical function enum_text(doc, node, values) result(ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: values(:)
    ok = .false.
    if (json_kind(doc, node) /= 'S') return
    ok = any(values == json_text(doc, node))
  end function

  function text_at(doc, parent, name) result(text)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: parent
    character(*), intent(in) :: name
    character(:), allocatable :: text
    integer :: node
    text = ''
    node = json_get(doc, parent, name)
    if (node > 0 .and. json_kind(doc, node) == 'S') text = json_text(doc, node)
  end function

  logical function only_keys(doc, parent, allowed) result(ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: parent
    character(*), intent(in) :: allowed(:)
    integer, allocatable :: children(:)
    integer :: i
    ok = .false.
    if (json_kind(doc, parent) /= 'O') return
    children = json_children(doc, parent)
    do i = 1, size(children)
      if (.not. any(allowed == doc%nodes(children(i))%name)) return
    end do
    ok = .true.
  end function

  logical function has_duplicate_keys(doc) result(duplicate)
    type(json_document), intent(in) :: doc
    integer, allocatable :: children(:)
    integer :: i, j, k
    duplicate = .false.
    do i = 1, size(doc%nodes)
      if (json_kind(doc, i) /= 'O') cycle
      children = json_children(doc, i)
      do j = 1, size(children)
        do k = 1, j - 1
          if (same_string(doc%nodes(children(j))%name, &
              doc%nodes(children(k))%name)) then
            duplicate = .true.
            return
          end if
        end do
      end do
    end do
  end function

  logical function schema_fail(report, path) result(failed)
    type(praxo_portable_report), intent(inout) :: report
    character(*), intent(in) :: path
    report%code = 'INVALID_SCHEMA'
    report%path = path
    failed = .false.
  end function

  logical function semantics_fail(report, path) result(failed)
    type(praxo_portable_report), intent(inout) :: report
    character(*), intent(in) :: path
    report%code = 'INVALID_SEMANTICS'
    report%path = path
    failed = .false.
  end function

  logical function schema_app(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: app, description
    ok = .false.
    app = json_get(doc, 1, 'app')
    if (app <= 0 .or. json_kind(doc, app) /= 'O') then
      ok = schema_fail(report, 'app')
      return
    end if
    if (.not. only_keys(doc, app, [character(len=20) :: 'name', 'description'])) then
      ok = schema_fail(report, 'app')
      return
    end if
    if (.not. token_text(text_at(doc, app, 'name'))) then
      ok = schema_fail(report, 'app.name')
      return
    end if
    description = json_get(doc, app, 'description')
    if (description > 0 .and. json_kind(doc, description) /= 'S') then
      ok = schema_fail(report, 'app.description')
      return
    end if
    ok = .true.
  end function

  logical function schema_model(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: model, params, child
    integer, allocatable :: children(:)
    integer :: i
    ok = .false.
    model = json_get(doc, 1, 'model')
    if (model <= 0 .or. json_kind(doc, model) /= 'O') then
      ok = schema_fail(report, 'model')
      return
    end if
    if (.not. only_keys(doc, model, [character(len=20) :: 'id', 'params'])) then
      ok = schema_fail(report, 'model')
      return
    end if
    if (.not. model_text(text_at(doc, model, 'id'))) then
      ok = schema_fail(report, 'model.id')
      return
    end if
    params = json_get(doc, model, 'params')
    if (params > 0) then
      if (json_kind(doc, params) /= 'O') then
        ok = schema_fail(report, 'model.params')
        return
      end if
      children = json_children(doc, params)
      do i = 1, size(children)
        child = children(i)
        if (json_kind(doc, child) == 'O' .or. json_kind(doc, child) == 'A' .or. &
            json_kind(doc, child) == 'Z') then
          ok = schema_fail(report, 'model.params')
          return
        end if
      end do
    end if
    ok = .true.
  end function

  logical function schema_tool(doc, tool, report) result(ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: tool
    type(praxo_portable_report), intent(inout) :: report
    integer :: value
    ok = .false.
    if (json_kind(doc, tool) /= 'O') then
      ok = schema_fail(report, 'tools')
      return
    end if
    if (.not. only_keys(doc, tool, [character(len=20) :: 'name', 'description', &
        'inputSchema', 'approval'])) then
      ok = schema_fail(report, 'tools')
      return
    end if
    if (.not. tool_text(text_at(doc, tool, 'name'))) then
      ok = schema_fail(report, 'tools[].name')
      return
    end if
    value = json_get(doc, tool, 'description')
    if (value > 0 .and. json_kind(doc, value) /= 'S') then
      ok = schema_fail(report, 'tools[].description')
      return
    end if
    value = json_get(doc, tool, 'inputSchema')
    if (value > 0 .and. json_kind(doc, value) /= 'O' .and. &
        json_kind(doc, value) /= 'A' .and. json_kind(doc, value) /= 'T' .and. &
        json_kind(doc, value) /= 'F') then
      ok = schema_fail(report, 'tools[].inputSchema')
      return
    end if
    value = json_get(doc, tool, 'approval')
    if (value > 0 .and. json_kind(doc, value) /= 'O') then
      ok = schema_fail(report, 'tools[].approval')
      return
    end if
    ok = .true.
  end function

  logical function schema_tools(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: tools
    integer, allocatable :: children(:)
    integer :: i
    ok = .false.
    tools = json_get(doc, 1, 'tools')
    if (tools <= 0) then
      ok = .true.
      return
    end if
    if (json_kind(doc, tools) /= 'A') then
      ok = schema_fail(report, 'tools')
      return
    end if
    children = json_children(doc, tools)
    do i = 1, size(children)
      if (.not. schema_tool(doc, children(i), report)) return
    end do
    ok = .true.
  end function

  logical function schema_mcp(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: servers, server, transport
    integer, allocatable :: children(:)
    integer :: i
    ok = .false.
    servers = json_get(doc, 1, 'mcp_servers')
    if (servers <= 0) then
      ok = .true.
      return
    end if
    if (json_kind(doc, servers) /= 'O') then
      ok = schema_fail(report, 'mcp_servers')
      return
    end if
    children = json_children(doc, servers)
    do i = 1, size(children)
      server = children(i)
      if (json_kind(doc, server) /= 'O') then
        ok = schema_fail(report, 'mcp_servers')
        return
      end if
      if (.not. only_keys(doc, server, [character(len=20) :: 'ref', 'transport'])) then
        ok = schema_fail(report, 'mcp_servers')
        return
      end if
      if (.not. token_text(text_at(doc, server, 'ref'))) then
        ok = schema_fail(report, 'mcp_servers[].ref')
        return
      end if
      transport = json_get(doc, server, 'transport')
      if (transport > 0 .and. &
          .not. enum_text(doc, transport, [character(len=20) :: 'stdio', 'http', 'sse'])) then
        ok = schema_fail(report, 'mcp_servers[].transport')
        return
      end if
    end do
    ok = .true.
  end function

  logical function schema_policy(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: policy, file
    ok = .false.
    policy = json_get(doc, 1, 'policy')
    if (policy <= 0) then
      ok = .true.
      return
    end if
    if (json_kind(doc, policy) /= 'O') then
      ok = schema_fail(report, 'policy')
      return
    end if
    if (.not. only_keys(doc, policy, [character(len=20) :: 'file'])) then
      ok = schema_fail(report, 'policy')
      return
    end if
    file = json_get(doc, policy, 'file')
    if (file > 0 .and. json_kind(doc, file) /= 'S') then
      ok = schema_fail(report, 'policy.file')
      return
    end if
    ok = .true.
  end function

  logical function schema_observability(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: observability, level
    ok = .false.
    observability = json_get(doc, 1, 'observability')
    if (observability <= 0) then
      ok = .true.
      return
    end if
    if (json_kind(doc, observability) /= 'O') then
      ok = schema_fail(report, 'observability')
      return
    end if
    if (.not. only_keys(doc, observability, [character(len=20) :: 'log_level'])) then
      ok = schema_fail(report, 'observability')
      return
    end if
    level = json_get(doc, observability, 'log_level')
    if (level > 0 .and. &
        .not. enum_text(doc, level, [character(len=20) :: 'debug', 'info', 'warn', 'error'])) then
      ok = schema_fail(report, 'observability.log_level')
      return
    end if
    ok = .true.
  end function

  logical function schema_profile(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: profile, value
    ok = .false.
    profile = json_get(doc, 1, 'profile')
    if (profile <= 0) then
      ok = .true.
      return
    end if
    if (json_kind(doc, profile) /= 'O') then
      ok = schema_fail(report, 'profile')
      return
    end if
    if (.not. only_keys(doc, profile, [character(len=20) :: 'mode', 'effort'])) then
      ok = schema_fail(report, 'profile')
      return
    end if
    value = json_get(doc, profile, 'mode')
    if (value > 0 .and. &
        .not. enum_text(doc, value, [character(len=20) :: 'neutral', 'react', 'reflexion'])) then
      ok = schema_fail(report, 'profile.mode')
      return
    end if
    value = json_get(doc, profile, 'effort')
    if (value > 0 .and. &
        .not. enum_text(doc, value, [character(len=20) :: 'low', 'medium', 'high'])) then
      ok = schema_fail(report, 'profile.effort')
      return
    end if
    ok = .true.
  end function

  logical function schema_extensions(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: extensions, extension, required
    integer, allocatable :: children(:)
    integer :: i
    ok = .false.
    extensions = json_get(doc, 1, 'extensions')
    if (extensions <= 0) then
      ok = .true.
      return
    end if
    if (json_kind(doc, extensions) /= 'A') then
      ok = schema_fail(report, 'extensions')
      return
    end if
    children = json_children(doc, extensions)
    do i = 1, size(children)
      extension = children(i)
      if (json_kind(doc, extension) /= 'O') then
        ok = schema_fail(report, 'extensions')
        return
      end if
      if (.not. only_keys(doc, extension, [character(len=20) :: 'id', 'required', 'config'])) then
        ok = schema_fail(report, 'extensions')
        return
      end if
      if (.not. id_text(text_at(doc, extension, 'id'))) then
        ok = schema_fail(report, 'extensions[].id')
        return
      end if
      required = json_get(doc, extension, 'required')
      if (required > 0 .and. json_kind(doc, required) /= 'T' .and. &
          json_kind(doc, required) /= 'F') then
        ok = schema_fail(report, 'extensions[].required')
        return
      end if
    end do
    ok = .true.
  end function

  logical function schema_root(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    ok = .false.
    if (.not. only_keys(doc, 1, [character(len=20) :: 'localId', &
        'core_config_version', 'app', 'model', 'tools', 'policy', &
        'mcp_servers', 'observability', 'extensions', 'profile'])) then
      ok = schema_fail(report, 'config')
      return
    end if
    if (.not. token_text(text_at(doc, 1, 'localId'))) then
      ok = schema_fail(report, 'localId')
      return
    end if
    if (text_at(doc, 1, 'core_config_version') /= '1.0') then
      ok = schema_fail(report, 'core_config_version')
      return
    end if
    if (.not. schema_app(doc, report)) return
    if (.not. schema_model(doc, report)) return
    if (.not. schema_tools(doc, report)) return
    if (.not. schema_mcp(doc, report)) return
    if (.not. schema_policy(doc, report)) return
    if (.not. schema_observability(doc, report)) return
    if (.not. schema_profile(doc, report)) return
    ok = schema_extensions(doc, report)
  end function

  logical function semantics_tools(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: tools
    integer, allocatable :: children(:)
    integer :: i, j
    ok = .false.
    tools = json_get(doc, 1, 'tools')
    if (tools <= 0 .or. json_kind(doc, tools) /= 'A') then
      ok = .true.
      return
    end if
    children = json_children(doc, tools)
    do i = 2, size(children)
      do j = 1, i - 1
        if (same_string(text_at(doc, children(i), 'name'), &
            text_at(doc, children(j), 'name'))) then
          ok = schema_fail(report, 'tools[].name')
          return
        end if
      end do
    end do
    ok = .true.
  end function

  logical function semantics_identity(doc, report) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    integer :: app
    ok = .false.
    app = json_get(doc, 1, 'app')
    if (app > 0 .and. json_kind(doc, app) == 'O') then
      if (same_string(text_at(doc, app, 'name'), text_at(doc, 1, 'localId'))) then
        ok = semantics_fail(report, 'app.name')
        return
      end if
    end if
    ok = .true.
  end function

  logical function semantics_extensions(doc, report, known) result(ok)
    type(json_document), intent(in) :: doc
    type(praxo_portable_report), intent(inout) :: report
    procedure(praxo_extension_known), optional :: known
    integer :: extensions, node
    integer, allocatable :: children(:)
    logical :: required_flag, accepted
    character(:), allocatable :: identifier
    integer :: i, j
    ok = .false.
    extensions = json_get(doc, 1, 'extensions')
    if (extensions <= 0 .or. json_kind(doc, extensions) /= 'A') then
      ok = .true.
      return
    end if
    children = json_children(doc, extensions)
    do i = 1, size(children)
      identifier = text_at(doc, children(i), 'id')
      do j = 1, i - 1
        if (same_string(text_at(doc, children(j), 'id'), identifier)) then
          ok = semantics_fail(report, 'extensions[].id')
          return
        end if
      end do
      required_flag = .true.
      node = json_get(doc, children(i), 'required')
      if (node > 0 .and. json_kind(doc, node) == 'F') required_flag = .false.
      if (required_flag) then
        accepted = .false.
        if (present(known)) accepted = known(identifier)
        if (.not. accepted) then
          ok = semantics_fail(report, 'extensions[].id')
          return
        end if
      end if
    end do
    ok = .true.
  end function

  subroutine initialize_config(config)
    type(praxo_portable_config), intent(out) :: config
    config%local_id = ''
    config%app_name = ''
    config%app_description = ''
    config%model_id = ''
    config%log_level = ''
    config%profile_mode = ''
    config%profile_effort = ''
    allocate(character(len=1) :: config%tools(0))
  end subroutine

  subroutine fill_config(doc, config)
    type(json_document), intent(in) :: doc
    type(praxo_portable_config), intent(inout) :: config
    integer :: app, model, observability, profile, tools
    integer, allocatable :: children(:)
    integer :: i, max_len
    config%local_id = text_at(doc, 1, 'localId')
    app = json_get(doc, 1, 'app')
    if (app > 0 .and. json_kind(doc, app) == 'O') then
      config%app_name = text_at(doc, app, 'name')
      config%app_description = text_at(doc, app, 'description')
    end if
    model = json_get(doc, 1, 'model')
    if (model > 0 .and. json_kind(doc, model) == 'O') then
      config%model_id = text_at(doc, model, 'id')
    end if
    observability = json_get(doc, 1, 'observability')
    if (observability > 0 .and. json_kind(doc, observability) == 'O') then
      config%log_level = text_at(doc, observability, 'log_level')
    end if
    profile = json_get(doc, 1, 'profile')
    if (profile > 0 .and. json_kind(doc, profile) == 'O') then
      config%profile_mode = text_at(doc, profile, 'mode')
      config%profile_effort = text_at(doc, profile, 'effort')
    end if
    tools = json_get(doc, 1, 'tools')
    if (tools > 0 .and. json_kind(doc, tools) == 'A') then
      children = json_children(doc, tools)
      max_len = 1
      do i = 1, size(children)
        max_len = max(max_len, len_trim(text_at(doc, children(i), 'name')))
      end do
      deallocate(config%tools)
      allocate(character(len=max_len) :: config%tools(size(children)))
      do i = 1, size(children)
        config%tools(i) = text_at(doc, children(i), 'name')
      end do
    end if
  end subroutine

  integer function praxo_portable_validate(raw, report, known) result(status)
    character(*), intent(in) :: raw
    type(praxo_portable_report), intent(out) :: report
    procedure(praxo_extension_known), optional :: known
    type(json_document) :: doc
    type(sdk_error) :: error
    report%code = ''
    report%path = ''
    call parse_json(raw, doc, error)
    if (error%failed()) then
      report%code = 'INVALID_JSON'
      report%path = 'config'
      status = PRAXO_PORTABLE_INVALID_JSON
      return
    end if
    if (has_duplicate_keys(doc)) then
      report%code = 'INVALID_JSON'
      report%path = 'config'
      status = PRAXO_PORTABLE_INVALID_JSON
      return
    end if
    if (.not. schema_root(doc, report)) then
      status = PRAXO_PORTABLE_INVALID_SCHEMA
      return
    end if
    if (.not. semantics_tools(doc, report)) then
      status = PRAXO_PORTABLE_INVALID_SCHEMA
      return
    end if
    if (.not. semantics_identity(doc, report)) then
      status = PRAXO_PORTABLE_INVALID_SEMANTICS
      return
    end if
    if (.not. semantics_extensions(doc, report, known)) then
      status = PRAXO_PORTABLE_INVALID_SEMANTICS
      return
    end if
    status = PRAXO_PORTABLE_OK
  end function

  integer function praxo_portable_load(raw, config, report, known) result(status)
    character(*), intent(in) :: raw
    type(praxo_portable_config), intent(out) :: config
    type(praxo_portable_report), intent(out) :: report
    procedure(praxo_extension_known), optional :: known
    type(json_document) :: doc
    type(sdk_error) :: error
    call initialize_config(config)
    status = praxo_portable_validate(raw, report, known)
    if (status /= PRAXO_PORTABLE_OK) return
    call parse_json(raw, doc, error)
    if (error%failed()) then
      report%code = 'INVALID_JSON'
      report%path = 'config'
      status = PRAXO_PORTABLE_INVALID_JSON
      return
    end if
    call fill_config(doc, config)
    status = PRAXO_PORTABLE_OK
  end function

  logical function praxo_portable_allows_tool(config, name) result(allowed)
    type(praxo_portable_config), intent(in) :: config
    character(*), intent(in) :: name
    integer :: i
    allowed = .false.
    do i = 1, size(config%tools)
      if (trim(config%tools(i)) == name) then
        allowed = .true.
        return
      end if
    end do
  end function
end module
