module praxo_contract04_schema
  use iso_fortran_env, only: int64
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text
  use praxo_contract04_diag, only: contract04_diagnostic
  use praxo_contract04_schema_util
  implicit none
  private
  public :: contract04_schema_diagnostics

  character(*), parameter :: API_VERSION = 'praxo.config/v1'
contains
  subroutine check_model(doc, model, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: model
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer :: node
    character(*), parameter :: path = 'agent.model'
    if (json_kind(doc, model) /= 'O') then
      call schema_add(diags, path)
      return
    end if
    call check_keys(doc, model, [character(16) :: 'adapter', 'model', 'baseUrl', &
      'credentials', 'timeoutMs'], [character(16) :: 'adapter', 'model'], path, diags)
    if (.not. is_nonempty_string(doc, json_get(doc, model, 'adapter'))) &
      call schema_add(diags, path//'.adapter')
    if (.not. is_nonempty_string(doc, json_get(doc, model, 'model'))) &
      call schema_add(diags, path//'.model')
    node = json_get(doc, model, 'baseUrl')
    if (node > 0) then
      if (json_kind(doc, node) /= 'S' .or. .not. http_url(json_text(doc, node))) &
        call schema_add(diags, path//'.baseUrl')
    end if
    node = json_get(doc, model, 'credentials')
    if (node > 0) then
      if (json_kind(doc, node) /= 'O') then
        call schema_add(diags, path//'.credentials')
      else
        call check_keys(doc, node, [character(16) :: 'apiKeyEnv'], &
          [character(16) :: 'apiKeyEnv'], path//'.credentials', diags)
        if (json_kind(doc, json_get(doc, node, 'apiKeyEnv')) /= 'S' .or. &
            .not. env_name(json_text(doc, json_get(doc, node, 'apiKeyEnv')))) &
          call schema_add(diags, path//'.credentials.apiKeyEnv')
      end if
    end if
    node = json_get(doc, model, 'timeoutMs')
    if (node > 0) then
      if (.not. valid_portable_int(doc, node, 1_int64)) call schema_add(diags, path//'.timeoutMs')
    end if
  end subroutine

  subroutine check_policy(doc, node, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    character(:), allocatable :: mode
    integer :: binding
    character(*), parameter :: path = 'agent.governance.policy'
    if (json_kind(doc, node) /= 'O') then
      call schema_add(diags, path)
      return
    end if
    call check_keys(doc, node, [character(16) :: 'mode', 'binding'], &
      [character(16) :: 'mode'], path, diags)
    mode = ''
    if (json_kind(doc, json_get(doc, node, 'mode')) == 'S') mode = json_text(doc, json_get(doc, node, 'mode'))
    if (mode /= 'required' .and. mode /= 'none') call schema_add(diags, path//'.mode')
    binding = json_get(doc, node, 'binding')
    if (binding > 0) then
      if (.not. is_nonempty_string(doc, binding)) call schema_add(diags, path//'.binding')
    end if
    if (mode == 'required' .and. binding == 0) call schema_add(diags, path//'.binding')
    if (mode /= 'required' .and. binding > 0) call schema_add(diags, path//'.binding')
  end subroutine

  subroutine check_scope(doc, node, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    character(:), allocatable :: mode
    integer :: names
    character(*), parameter :: path = 'agent.governance.toolScope'
    if (json_kind(doc, node) /= 'O') then
      call schema_add(diags, path)
      return
    end if
    call check_keys(doc, node, [character(16) :: 'mode', 'names'], &
      [character(16) :: 'mode'], path, diags)
    mode = ''
    if (json_kind(doc, json_get(doc, node, 'mode')) == 'S') mode = json_text(doc, json_get(doc, node, 'mode'))
    if (mode /= 'none' .and. mode /= 'named' .and. mode /= 'all-registered') &
      call schema_add(diags, path//'.mode')
    names = json_get(doc, node, 'names')
    if (names > 0) then
      if (.not. unique_nonempty_strings(doc, names)) call schema_add(diags, path//'.names')
    end if
    if (mode == 'named' .and. names == 0) call schema_add(diags, path//'.names')
    if (mode /= 'named' .and. names > 0) call schema_add(diags, path//'.names')
  end subroutine

  subroutine check_tools(doc, node, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer, allocatable :: children(:)
    integer :: i, entry
    character(*), parameter :: path = 'agent.tools'
    if (json_kind(doc, node) /= 'A') then
      call schema_add(diags, path)
      return
    end if
    children = json_children(doc, node)
    do i = 1, size(children)
      entry = children(i)
      if (json_kind(doc, entry) /= 'O') then
        call schema_add(diags, path)
        cycle
      end if
      call check_keys(doc, entry, [character(16) :: 'name', 'binding'], &
        [character(16) :: 'name', 'binding'], path, diags)
      if (.not. is_nonempty_string(doc, json_get(doc, entry, 'name'))) &
        call schema_add(diags, path//'[].name')
      if (.not. is_nonempty_string(doc, json_get(doc, entry, 'binding'))) &
        call schema_add(diags, path//'[].binding')
    end do
  end subroutine

  subroutine check_governance(doc, node, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer :: child
    character(*), parameter :: path = 'agent.governance'
    if (json_kind(doc, node) /= 'O') then
      call schema_add(diags, path)
      return
    end if
    call check_keys(doc, node, [character(16) :: 'policy', 'toolScope'], &
      [character(16) :: 'toolScope'], path, diags)
    child = json_get(doc, node, 'policy')
    if (child > 0) call check_policy(doc, child, diags)
    child = json_get(doc, node, 'toolScope')
    if (child > 0) call check_scope(doc, child, diags)
  end subroutine

  subroutine check_agent(doc, node, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer :: child, i
    integer, allocatable :: children(:)
    character(:), allocatable :: text
    character(*), parameter :: path = 'agent'
    if (json_kind(doc, node) /= 'O') then
      call schema_add(diags, path)
      return
    end if
    call check_keys(doc, node, [character(16) :: 'model', 'governance', 'tools', &
      'limits', 'requirements'], [character(16) :: 'model', 'governance'], path, diags)
    child = json_get(doc, node, 'model')
    if (child > 0) call check_model(doc, child, diags)
    child = json_get(doc, node, 'governance')
    if (child > 0) call check_governance(doc, child, diags)
    child = json_get(doc, node, 'tools')
    if (child > 0) call check_tools(doc, child, diags)
    child = json_get(doc, node, 'limits')
    if (child > 0) then
      if (json_kind(doc, child) /= 'O') then
        call schema_add(diags, path//'.limits')
      else
        call check_keys(doc, child, [character(16) :: 'maxSteps'], &
          [character(16) :: ''], path//'.limits', diags)
        i = json_get(doc, child, 'maxSteps')
        if (i > 0) then
          if (.not. valid_portable_int(doc, i, 1_int64)) &
            call schema_add(diags, path//'.limits.maxSteps')
        end if
      end if
    end if
    child = json_get(doc, node, 'requirements')
    if (child > 0) then
      if (json_kind(doc, child) /= 'A') then
        call schema_add(diags, path//'.requirements')
      else
        children = json_children(doc, child)
        do i = 1, size(children)
          if (json_kind(doc, children(i)) /= 'S') then
            call schema_add(diags, path//'.requirements')
          else
            text = json_text(doc, children(i))
            if (.not. requirement_id(text)) call schema_add(diags, path//'.requirements')
            if (count_match(doc, children, i, text) > 0) &
              call schema_add(diags, path//'.requirements')
          end if
        end do
      end if
    end if
  end subroutine

  subroutine check_extensions(doc, node, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer, allocatable :: children(:)
    integer :: i, entry, child
    character(*), parameter :: path = 'extensions'
    if (json_kind(doc, node) /= 'A') then
      call schema_add(diags, path)
      return
    end if
    children = json_children(doc, node)
    do i = 1, size(children)
      entry = children(i)
      if (json_kind(doc, entry) /= 'O') then
        call schema_add(diags, path)
        cycle
      end if
      call check_keys(doc, entry, [character(16) :: 'id', 'required', 'config'], &
        [character(16) :: 'id'], path, diags)
      child = json_get(doc, entry, 'id')
      if (json_kind(doc, child) /= 'S' .or. .not. versioned_id(json_text(doc, child), .true.)) &
        call schema_add(diags, path//'[].id')
      child = json_get(doc, entry, 'required')
      if (child > 0) then
        if (json_kind(doc, child) /= 'T' .and. json_kind(doc, child) /= 'F') &
          call schema_add(diags, path//'[].required')
      end if
      child = json_get(doc, entry, 'config')
      if (child > 0) then
        if (json_kind(doc, child) /= 'O') call schema_add(diags, path//'[].config')
      end if
    end do
  end subroutine

  subroutine check_mcp(doc, node, diags)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer, allocatable :: children(:), caps(:)
    integer :: i, j, entry, child
    character(:), allocatable :: text
    character(*), parameter :: path = 'mcpServers'
    if (json_kind(doc, node) /= 'A') then
      call schema_add(diags, path)
      return
    end if
    children = json_children(doc, node)
    do i = 1, size(children)
      entry = children(i)
      if (json_kind(doc, entry) /= 'O') then
        call schema_add(diags, path)
        cycle
      end if
      call check_keys(doc, entry, [character(16) :: 'id', 'transport', 'required', &
        'capabilities', 'binding'], [character(16) :: 'id', 'transport', 'binding'], &
        path, diags)
      child = json_get(doc, entry, 'id')
      if (json_kind(doc, child) /= 'S' .or. .not. versioned_id(json_text(doc, child), .false.)) &
        call schema_add(diags, path//'[].id')
      child = json_get(doc, entry, 'transport')
      if (json_kind(doc, child) /= 'S' .or. json_text(doc, child) /= 'host-bound') &
        call schema_add(diags, path//'[].transport')
      child = json_get(doc, entry, 'binding')
      if (.not. is_nonempty_string(doc, child)) call schema_add(diags, path//'[].binding')
      child = json_get(doc, entry, 'required')
      if (child > 0) then
        if (json_kind(doc, child) /= 'T' .and. json_kind(doc, child) /= 'F') &
          call schema_add(diags, path//'[].required')
      end if
      child = json_get(doc, entry, 'capabilities')
      if (child > 0) then
        if (json_kind(doc, child) /= 'A') then
          call schema_add(diags, path//'[].capabilities')
        else
          caps = json_children(doc, child)
          do j = 1, size(caps)
            if (json_kind(doc, caps(j)) /= 'S') then
              call schema_add(diags, path//'[].capabilities')
              cycle
            end if
            text = json_text(doc, caps(j))
            if (.not. in_list(text, [character(16) :: 'tools.list', 'tools.call', 'tools.read'])) &
              call schema_add(diags, path//'[].capabilities')
            if (count_match(doc, caps, j, text) > 0) &
              call schema_add(diags, path//'[].capabilities')
          end do
        end if
      end if
    end do
  end subroutine

  subroutine contract04_schema_diagnostics(doc, diags)
    type(json_document), intent(in) :: doc
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer :: child
    if (json_kind(doc, 1) /= 'O') then
      call schema_add(diags, '')
      return
    end if
    call check_keys(doc, 1, [character(16) :: 'apiVersion', 'contractVersion', &
      'agent', 'extensions', 'mcpServers'], [character(16) :: 'apiVersion', &
      'contractVersion', 'agent'], '', diags)
    child = json_get(doc, 1, 'apiVersion')
    if (json_kind(doc, child) /= 'S' .or. json_text(doc, child) /= API_VERSION) &
      call schema_add(diags, 'apiVersion')
    child = json_get(doc, 1, 'contractVersion')
    if (json_kind(doc, child) /= 'S' .or. .not. is_semver(json_text(doc, child))) &
      call schema_add(diags, 'contractVersion')
    child = json_get(doc, 1, 'agent')
    if (child > 0) call check_agent(doc, child, diags)
    child = json_get(doc, 1, 'extensions')
    if (child > 0) call check_extensions(doc, child, diags)
    child = json_get(doc, 1, 'mcpServers')
    if (child > 0) call check_mcp(doc, child, diags)
  end subroutine
end module praxo_contract04_schema
