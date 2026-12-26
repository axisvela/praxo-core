module praxo_contract04_validate
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_add_diagnostic, &
    contract04_sort_diagnostics
  use praxo_contract04_json, only: contract04_parse_document
  use praxo_contract04_schema, only: contract04_schema_diagnostics
  implicit none
  private
  public :: contract04_semantic_diagnostics, contract04_validate_document
  public :: contract04_validate_text, contract04_binding_safe, contract04_semver_ok

contains
  logical function contract04_semver_ok(text) result(ok)
    character(*), intent(in) :: text
    integer :: i, parts, digits
    ok = .false.
    if (len(text) == 0) return
    parts = 1
    digits = 0
    do i = 1, len(text)
      if (text(i:i) == '.') then
        if (digits == 0) return
        parts = parts + 1
        digits = 0
      else if (text(i:i) >= '0' .and. text(i:i) <= '9') then
        digits = digits + 1
      else
        return
      end if
    end do
    ok = parts == 3 .and. digits > 0
  end function

  logical function contract04_binding_safe(value) result(ok)
    character(*), intent(in) :: value
    integer :: i, byte
    ok = .false.
    if (len(value) == 0) return
    if (value(1:1) == '.') return
    if (index(value, '://') > 0) return
    if (index(value, '/') > 0) return
    if (index(value, achar(92)) > 0) return
    if (index(value, ' ') > 0) return
    do i = 1, len(value)
      byte = iachar(value(i:i))
      if (byte == 9 .or. byte == 10) return
    end do
    ok = .true.
  end function

  integer function mapping(doc, parent, key) result(node)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: parent
    character(*), intent(in) :: key
    node = json_get(doc, parent, key)
    if (node > 0) then
      if (json_kind(doc, node) /= 'O') node = 0
    end if
  end function

  subroutine add_semantic(diags, code, path, message)
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    character(*), intent(in) :: code, path, message
    call contract04_add_diagnostic(diags, 'semantics', code, path, message)
  end subroutine

  subroutine contract04_semantic_diagnostics(doc, host_allow_no_policy, expected_contract, diags)
    type(json_document), intent(in) :: doc
    logical, intent(in) :: host_allow_no_policy
    character(*), intent(in) :: expected_contract
    type(contract04_diagnostic), allocatable, intent(inout) :: diags(:)
    integer :: child, agent, governance, policy, scope, tools, servers, extensions
    integer :: i, j, node
    integer, allocatable :: children(:), name_nodes(:)
    character(:), allocatable :: text, version
    logical :: duplicate
    character(:), allocatable :: declared_tools(:), duplicate_tools(:)
    character(:), allocatable :: declared_ids(:), duplicate_ids(:)
    version = ''
    child = json_get(doc, 1, 'contractVersion')
    if (json_kind(doc, child) == 'S') version = json_text(doc, child)
    if (contract04_semver_ok(version) .and. version /= expected_contract) then
      call add_semantic(diags, 'CONFIG_CONTRACT_UNSUPPORTED', 'contractVersion', &
        'execution contract must match installed release')
    end if
    agent = mapping(doc, 1, 'agent')
    governance = mapping(doc, agent, 'governance')
    policy = mapping(doc, governance, 'policy')
    if (policy == 0) then
      call add_semantic(diags, 'CONFIG_POLICY_REQUIRED', 'agent.governance.policy', &
        'policy must be explicitly configured or explicitly opted out')
    end if
    child = json_get(doc, policy, 'mode')
    if (json_kind(doc, child) == 'S') then
      if (json_text(doc, child) == 'none' .and. .not. host_allow_no_policy) then
        call add_semantic(diags, 'CONFIG_POLICY_NOT_PERMITTED', &
          'agent.governance.policy.mode', 'no-policy mode requires trusted host opt-in')
      end if
    end if
    child = json_get(doc, policy, 'binding')
    if (json_kind(doc, child) == 'S') then
      if (.not. contract04_binding_safe(json_text(doc, child))) then
        call add_semantic(diags, 'CONFIG_BINDING_INVALID', &
          'agent.governance.policy.binding', 'binding must be a stable identifier')
      end if
    end if
    allocate(character(len=1) :: declared_tools(0))
    allocate(character(len=1) :: duplicate_tools(0))
    tools = json_get(doc, agent, 'tools')
    if (json_kind(doc, tools) == 'A') then
      children = json_children(doc, tools)
      do i = 1, size(children)
        node = children(i)
        text = ''
        child = json_get(doc, node, 'name')
        if (json_kind(doc, child) == 'S') then
          text = json_text(doc, child)
          duplicate = .false.
          do j = 1, size(declared_tools)
            if (declared_tools(j) == text) duplicate = .true.
          end do
          if (duplicate) then
            duplicate = .false.
            do j = 1, size(duplicate_tools)
              if (duplicate_tools(j) == text) duplicate = .true.
            end do
            if (.not. duplicate) call append_text(duplicate_tools, text)
          else
            call append_text(declared_tools, text)
          end if
        end if
        child = json_get(doc, node, 'binding')
        if (json_kind(doc, child) == 'S') then
          if (.not. contract04_binding_safe(json_text(doc, child))) then
            call add_semantic(diags, 'CONFIG_BINDING_INVALID', &
              'agent.tools[].binding', 'binding must be a stable identifier')
          end if
        end if
      end do
    end if
    do i = 1, size(duplicate_tools)
      call add_semantic(diags, 'CONFIG_DUPLICATE_TOOL', 'agent.tools', &
        'duplicate tool name')
    end do
    scope = mapping(doc, governance, 'toolScope')
    child = json_get(doc, scope, 'mode')
    if (json_kind(doc, child) == 'S' .and. json_text(doc, child) == 'named') then
      child = json_get(doc, scope, 'names')
      if (json_kind(doc, child) == 'A') then
        name_nodes = json_children(doc, child)
        do i = 1, size(name_nodes)
          if (json_kind(doc, name_nodes(i)) == 'S') then
            text = json_text(doc, name_nodes(i))
            duplicate = .false.
            do j = 1, size(declared_tools)
              if (declared_tools(j) == text) duplicate = .true.
            end do
            if (.not. duplicate) call add_semantic(diags, 'CONFIG_SCOPE_UNKNOWN_TOOL', &
              'agent.governance.toolScope.names', 'named scope references undeclared tool')
          end if
        end do
      end if
    end if
    allocate(character(len=1) :: declared_ids(0))
    allocate(character(len=1) :: duplicate_ids(0))
    extensions = json_get(doc, 1, 'extensions')
    if (json_kind(doc, extensions) == 'A') then
      children = json_children(doc, extensions)
      do i = 1, size(children)
        child = json_get(doc, children(i), 'id')
        if (json_kind(doc, child) == 'S') then
          text = json_text(doc, child)
          duplicate = .false.
          do j = 1, size(declared_ids)
            if (declared_ids(j) == text) duplicate = .true.
          end do
          if (duplicate) then
            call append_text(duplicate_ids, text)
          else
            call append_text(declared_ids, text)
          end if
        end if
      end do
    end if
    if (size(duplicate_ids) > 0) then
      call add_semantic(diags, 'CONFIG_DUPLICATE_EXTENSION', 'extensions', &
        'duplicate extension id')
    end if
    deallocate(declared_ids)
    deallocate(duplicate_ids)
    allocate(character(len=1) :: declared_ids(0))
    allocate(character(len=1) :: duplicate_ids(0))
    servers = json_get(doc, 1, 'mcpServers')
    if (json_kind(doc, servers) == 'A') then
      children = json_children(doc, servers)
      do i = 1, size(children)
        node = children(i)
        child = json_get(doc, node, 'id')
        if (json_kind(doc, child) == 'S') then
          text = json_text(doc, child)
          duplicate = .false.
          do j = 1, size(declared_ids)
            if (declared_ids(j) == text) duplicate = .true.
          end do
          if (duplicate) then
            call append_text(duplicate_ids, text)
          else
            call append_text(declared_ids, text)
          end if
        end if
        child = json_get(doc, node, 'binding')
        if (json_kind(doc, child) == 'S') then
          text = json_text(doc, child)
          if (len(text) > 0 .and. .not. contract04_binding_safe(text)) then
            call add_semantic(diags, 'CONFIG_BINDING_INVALID', &
              'mcpServers[].binding', 'binding must be a stable identifier')
          end if
        end if
      end do
    end if
    if (size(duplicate_ids) > 0) then
      call add_semantic(diags, 'CONFIG_DUPLICATE_MCP_SERVER', 'mcpServers', &
        'duplicate MCP server id')
    end if
  end subroutine

  subroutine append_text(items, value)
    character(:), allocatable, intent(inout) :: items(:)
    character(*), intent(in) :: value
    character(:), allocatable :: expanded(:)
    integer :: count
    count = size(items)
    allocate(character(len=len(value)) :: expanded(count + 1))
    if (count > 0) expanded(:count) = items
    expanded(count + 1) = value
    call move_alloc(expanded, items)
  end subroutine

  subroutine contract04_validate_document(doc, host_allow_no_policy, expected_contract, diags)
    type(json_document), intent(in) :: doc
    logical, intent(in) :: host_allow_no_policy
    character(*), intent(in) :: expected_contract
    type(contract04_diagnostic), allocatable, intent(out) :: diags(:)
    allocate(diags(0))
    call contract04_schema_diagnostics(doc, diags)
    call contract04_semantic_diagnostics(doc, host_allow_no_policy, expected_contract, diags)
    call contract04_sort_diagnostics(diags)
  end subroutine

  subroutine contract04_validate_text(raw, host_allow_no_policy, expected_contract, diags)
    character(*), intent(in) :: raw
    logical, intent(in) :: host_allow_no_policy
    character(*), intent(in) :: expected_contract
    type(contract04_diagnostic), allocatable, intent(out) :: diags(:)
    type(json_document) :: doc
    logical :: ok
    character(:), allocatable :: code
    call contract04_parse_document(raw, doc, ok, code)
    if (.not. ok) then
      allocate(diags(1))
      diags(1)%stage = 'parse'
      diags(1)%code = code
      diags(1)%path = ''
      diags(1)%message = 'configuration parse failed'
      return
    end if
    call contract04_validate_document(doc, host_allow_no_policy, expected_contract, diags)
  end subroutine
end module
