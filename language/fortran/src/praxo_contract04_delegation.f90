module praxo_contract04_delegation
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, action, decision
  use praxo_interfaces, only: policy, registry, tool
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text
  use praxo_contract04_json, only: contract04_parse_document, contract04_optional_text, contract04_json_int
  use praxo_contract04_delegation_types
  use praxo_contract04_delegation_util
  use praxo_contract04_delegation_state
  implicit none
  private
  public :: contract04_delegation_init, contract04_delegation_init_json
  public :: contract04_delegation_root, contract04_delegation_admit
  public :: contract04_delegation_authorize_code, contract04_delegation_reserve
  public :: contract04_delegation_dispatch, contract04_delegation_release
  public :: contract04_delegation_cancel, contract04_delegation_call
  public :: contract04_delegation_reject_code, contract04_unit_index

  integer :: next_manager_id = 0
contains
  subroutine contract04_delegation_init_json(manager, raw_root, registry_ptr, policies, error)
    type(contract04_delegation_manager), intent(out) :: manager
    character(*), intent(in) :: raw_root
    type(registry), pointer, optional :: registry_ptr
    type(contract04_policy_ref), allocatable, intent(in), optional :: policies(:)
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: code, tools(:), delegable(:), ceiling(:), denied(:)
    integer(int64) :: depth_value, limits(3)
    logical :: ok, ok_depth, ok_limits, ok_tools, ok_del, ok_ceil, ok_denied, policy_error
    integer :: node
    error%code = ''
    call contract04_parse_document(raw_root, doc, ok, code)
    if (.not. ok) then
      call delegation_error(error, 'delegation root is not valid JSON')
      return
    end if
    ok_depth = node_is_int(doc, json_get(doc, 1, 'maxDepth'), 0_int64, 2147483647_int64, depth_value)
    call parse_root_limits(doc, json_get(doc, 1, 'limits'), limits, ok_limits)
    if (.not. ok_depth .or. .not. ok_limits) then
      call delegation_error(error, 'invalid explicit budget or depth')
      return
    end if
    call parse_string_array(doc, json_get(doc, 1, 'tools'), tools, ok_tools)
    call parse_string_array(doc, json_get(doc, 1, 'delegable'), delegable, ok_del)
    call parse_string_array(doc, json_get(doc, 1, 'ceiling'), ceiling, ok_ceil)
    if (.not. ok_tools .or. .not. ok_del .or. .not. ok_ceil) then
      call delegation_error(error, 'invalid delegation scope')
      return
    end if
    node = json_get(doc, 1, 'deniedTools')
    if (node > 0) then
      call parse_string_array(doc, node, denied, ok_denied)
      if (.not. ok_denied) then
        call delegation_error(error, 'invalid denied tools')
        return
      end if
    else
      allocate(character(len=1) :: denied(0))
    end if
    policy_error = .false.
    node = json_get(doc, 1, 'policyError')
    if (node > 0) then
      if (json_kind(doc, node) == 'T') policy_error = .true.
      if (json_kind(doc, node) /= 'T' .and. json_kind(doc, node) /= 'F') then
        call delegation_error(error, 'invalid policy error flag')
        return
      end if
    end if
    call contract04_delegation_init(manager, int(depth_value), limits, tools, delegable, &
      ceiling, registry_ptr, policies, denied, policy_error, error)
  end subroutine

  subroutine contract04_delegation_init(manager, max_depth, limits, tools, delegable, &
      ceiling, registry_ptr, policies, denied, policy_error, error)
    type(contract04_delegation_manager), intent(out) :: manager
    integer, intent(in) :: max_depth
    integer(int64), intent(in) :: limits(3)
    character(:), allocatable, intent(in) :: tools(:), delegable(:), ceiling(:)
    type(registry), pointer, optional :: registry_ptr
    type(contract04_policy_ref), allocatable, intent(in), optional :: policies(:)
    character(:), allocatable, intent(in), optional :: denied(:)
    logical, intent(in), optional :: policy_error
    type(sdk_error), intent(out) :: error
    type(contract04_node) :: root
    type(contract04_frozen_tool) :: frozen
    class(tool), allocatable :: snapshot
    logical :: found
    integer :: i
    error%code = ''
    if (max_depth < 0 .or. max_depth > 2147483647) then
      call delegation_error(error, 'invalid explicit depth')
      return
    end if
    do i = 1, 3
      if (limits(i) < 0_int64 .or. limits(i) > 2147483647_int64) then
        call delegation_error(error, 'invalid explicit budget')
        return
      end if
    end do
    next_manager_id = next_manager_id + 1
    manager%id = next_manager_id
    manager%max_depth = max_depth
    manager%limits = limits
    manager%consumed = 0_int64
    manager%effects = 0_int64
    manager%paused = .false.
    manager%sequence = 0
    allocate(manager%nodes(1))
    allocate(manager%reservations(0))
    allocate(character(len=1) :: manager%used_ids(0))
    allocate(manager%frozen_tools(0))
    allocate(manager%tasks(0))
    root%id = 'root'
    root%parent_index = 0
    root%depth = 0
    root%tools = intersect_names(tools, ceiling)
    root%delegable = delegable
    allocate(character(len=1) :: root%denied(0))
    if (present(denied)) then
      do i = 1, size(denied)
        call append_text(root%denied, denied(i), .true.)
      end do
    end if
    root%policy_error = .false.
    if (present(policy_error)) root%policy_error = policy_error
    root%cancelled = .false.
    allocate(root%policies(0))
    if (present(policies)) then
      do i = 1, size(policies)
        call append_policy(root%policies, policies(i))
      end do
    end if
    manager%nodes(1) = root
    if (present(registry_ptr)) then
      if (associated(registry_ptr)) then
        do i = 1, size(root%tools)
          call registry_ptr%snapshot(trim(root%tools(i)), snapshot, found)
          if (found) then
            frozen%name = trim(root%tools(i))
            if (allocated(frozen%value)) deallocate(frozen%value)
            allocate(frozen%value, source=snapshot)
            call append_frozen(manager%frozen_tools, frozen)
          end if
          if (allocated(snapshot)) deallocate(snapshot)
        end do
      end if
    end if
  end subroutine

  subroutine append_policy(items, item)
    type(contract04_policy_ref), allocatable, intent(inout) :: items(:)
    type(contract04_policy_ref), intent(in) :: item
    type(contract04_policy_ref), allocatable :: expanded(:)
    integer :: count
    count = size(items)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = items
    expanded(count + 1) = item
    call move_alloc(expanded, items)
  end subroutine

  subroutine append_frozen(items, item)
    type(contract04_frozen_tool), allocatable, intent(inout) :: items(:)
    type(contract04_frozen_tool), intent(in) :: item
    type(contract04_frozen_tool), allocatable :: expanded(:)
    integer :: count
    count = size(items)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = items
    expanded(count + 1)%name = item%name
    if (allocated(item%value)) allocate(expanded(count + 1)%value, source=item%value)
    call move_alloc(expanded, items)
  end subroutine

  function contract04_delegation_root(manager) result(parent)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_parent) :: parent
    parent = make_parent(manager, 1)
  end function

  function contract04_delegation_authorize_code(manager, parent, unit, tool_name, &
      action_value, has_action) result(outcome)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_parent), intent(in) :: parent
    character(*), intent(in) :: unit
    character(*), intent(in), optional :: tool_name
    type(action), intent(in), optional :: action_value
    logical, intent(in), optional :: has_action
    character(:), allocatable :: outcome
    character(:), allocatable :: name
    name = ''
    if (present(tool_name)) name = tool_name
    outcome = authorize_node(manager, parent, unit, name, action_value, has_action)
  end function

  subroutine contract04_delegation_admit(manager, parent, tools, identity, denied, &
      child_policy, request, result)
    type(contract04_delegation_manager), intent(inout) :: manager
    type(contract04_parent), intent(in) :: parent
    character(:), allocatable, intent(in) :: tools(:)
    character(*), intent(in), optional :: identity
    character(:), allocatable, intent(in), optional :: denied(:)
    type(contract04_policy_ref), intent(in), optional :: child_policy
    type(contract04_launch_request), intent(in), optional :: request
    type(contract04_admission), intent(out) :: result
    type(contract04_node) :: child
    type(contract04_node), allocatable :: expanded(:)
    character(:), allocatable :: id, parent_tools(:), scope(:)
    integer :: i, new_index, count
    result%outcome = ''
    result%parent%valid = .false.
    if (present(request)) then
      if (request%depth .or. request%max_depth .or. request%limits .or. &
          request%ledger .or. request%allow_no_policy .or. request%policy) then
        result%outcome = 'reset-denied'
        return
      end if
    end if
    if (.not. node_owned(manager, parent)) then
      result%outcome = 'parent-denied'
      return
    end if
    if (manager%nodes(parent%node_index)%cancelled) then
      result%outcome = 'cancelled'
      return
    end if
    if (present(identity)) then
      id = identity
    else
      id = ''
    end if
    if (len_trim(id) == 0) then
      manager%sequence = manager%sequence + 1
      id = 'child-'//int_text(manager%sequence)
    end if
    if (identity_exists(manager, id)) then
      result%outcome = 'identity-denied'
      return
    end if
    if (manager%nodes(parent%node_index)%depth + 1 > manager%max_depth) then
      result%outcome = 'depth-denied'
      return
    end if
    parent_tools = intersect_names(manager%nodes(parent%node_index)%tools, &
      manager%nodes(parent%node_index)%delegable)
    scope = unique_names(tools)
    do i = 1, size(scope)
      if (.not. in_list(scope(i), parent_tools)) then
        result%outcome = 'scope-denied'
        return
      end if
    end do
    if (.not. reservation_available(manager, 1)) then
      result%outcome = 'budget-denied'
      return
    end if
    manager%consumed(1) = manager%consumed(1) + 1_int64
    child%id = id
    child%parent_index = parent%node_index
    child%depth = manager%nodes(parent%node_index)%depth + 1
    child%tools = scope
    child%delegable = intersect_names(scope, manager%nodes(parent%node_index)%delegable)
    allocate(character(len=1) :: child%denied(0))
    do i = 1, size(manager%nodes(parent%node_index)%denied)
      call append_text(child%denied, manager%nodes(parent%node_index)%denied(i), .true.)
    end do
    if (present(denied)) then
      do i = 1, size(denied)
        call append_text(child%denied, denied(i), .true.)
      end do
    end if
    child%policy_error = manager%nodes(parent%node_index)%policy_error
    child%cancelled = .false.
    allocate(child%policies(0))
    do i = 1, size(manager%nodes(parent%node_index)%policies)
      call append_policy(child%policies, manager%nodes(parent%node_index)%policies(i))
    end do
    if (present(child_policy)) call append_policy(child%policies, child_policy)
    count = size(manager%nodes)
    allocate(expanded(count + 1))
    expanded(:count) = manager%nodes
    expanded(count + 1) = child
    call move_alloc(expanded, manager%nodes)
    new_index = count + 1
    result%outcome = 'admitted'
    result%parent = make_parent(manager, new_index)
  end subroutine

  subroutine contract04_delegation_reserve(manager, parent, unit, identity, result, &
      tool_name, action_value, has_action)
    type(contract04_delegation_manager), intent(inout) :: manager
    type(contract04_parent), intent(in) :: parent
    character(*), intent(in) :: unit, identity
    type(contract04_reservation_result), intent(out) :: result
    character(*), intent(in), optional :: tool_name
    type(action), intent(in), optional :: action_value
    logical, intent(in), optional :: has_action
    type(contract04_reservation) :: reservation
    type(contract04_reservation), allocatable :: expanded(:)
    character(:), allocatable :: name, outcome
    integer :: idx, count
    name = ''
    if (present(tool_name)) name = tool_name
    outcome = authorize_node(manager, parent, unit, name, action_value, has_action)
    if (outcome /= 'allowed') then
      result%outcome = outcome
      result%reservation_id = ''
      return
    end if
    if (used_identity(manager, identity)) then
      result%outcome = 'reservation-denied'
      result%reservation_id = ''
      return
    end if
    idx = contract04_unit_index(unit)
    if (idx == 0 .or. .not. reservation_available(manager, idx)) then
      result%outcome = 'budget-denied'
      result%reservation_id = ''
      return
    end if
    reservation%active = .true.
    reservation%identity = identity
    reservation%unit = unit
    reservation%tool = name
    reservation%node_index = parent%node_index
    reservation%has_action = .false.
    if (present(has_action)) reservation%has_action = has_action
    reservation%action_value%kind = ''
    reservation%action_value%session_id = ''
    reservation%action_value%tool_name = name
    reservation%action_value%arguments = '{}'
    if (present(action_value)) then
      reservation%action_value%kind = string_val(action_value%kind)
      reservation%action_value%session_id = string_val(action_value%session_id)
      reservation%action_value%tool_name = string_val(action_value%tool_name)
      reservation%action_value%arguments = string_val(action_value%arguments)
      if (len_trim(reservation%action_value%arguments) == 0) reservation%action_value%arguments = '{}'
    end if
    count = size(manager%reservations)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = manager%reservations
    expanded(count + 1) = reservation
    call move_alloc(expanded, manager%reservations)
    call append_text(manager%used_ids, identity)
    result%outcome = 'reserved'
    result%reservation_id = identity
  end subroutine

  function contract04_delegation_dispatch(manager, identity) result(outcome)
    type(contract04_delegation_manager), intent(inout) :: manager
    character(*), intent(in) :: identity
    character(:), allocatable :: outcome
    type(contract04_parent) :: parent
    type(action) :: saved_action
    integer :: index, unit_idx
    logical :: has_action
    index = find_reservation(manager, identity, .true.)
    if (index == 0) then
      outcome = 'reservation-denied'
      return
    end if
    manager%reservations(index)%active = .false.
    parent = make_parent(manager, manager%reservations(index)%node_index)
    saved_action = manager%reservations(index)%action_value
    has_action = manager%reservations(index)%has_action
    outcome = authorize_node(manager, parent, manager%reservations(index)%unit, &
      manager%reservations(index)%tool, saved_action, has_action)
    if (outcome /= 'allowed') return
    unit_idx = contract04_unit_index(manager%reservations(index)%unit)
    manager%consumed(unit_idx) = manager%consumed(unit_idx) + 1_int64
    if (manager%reservations(index)%unit == 'toolCalls') manager%effects = manager%effects + 1_int64
    outcome = 'dispatched'
  end function

  function contract04_delegation_release(manager, identity) result(outcome)
    type(contract04_delegation_manager), intent(inout) :: manager
    character(*), intent(in) :: identity
    character(:), allocatable :: outcome
    integer :: index
    index = find_reservation(manager, identity, .true.)
    if (index == 0) then
      outcome = 'reservation-denied'
      return
    end if
    manager%reservations(index)%active = .false.
    outcome = 'released'
  end function

  function contract04_delegation_cancel(manager, parent) result(outcome)
    type(contract04_delegation_manager), intent(inout) :: manager
    type(contract04_parent), intent(in) :: parent
    character(:), allocatable :: outcome
    integer :: i
    if (.not. node_owned(manager, parent)) then
      outcome = 'parent-denied'
      return
    end if
    do i = 1, size(manager%nodes)
      if (descendant_of(manager, i, parent%node_index)) manager%nodes(i)%cancelled = .true.
    end do
    do i = 1, size(manager%reservations)
      if (.not. manager%reservations(i)%active) cycle
      if (manager%nodes(manager%reservations(i)%node_index)%cancelled) &
        manager%reservations(i)%active = .false.
    end do
    do i = 1, size(manager%tasks)
      if (.not. manager%tasks(i)%active .or. manager%tasks(i)%done) cycle
      if (manager%tasks(i)%state /= 'queued') cycle
      if (node_owned(manager, manager%tasks(i)%parent)) then
        if (manager%nodes(manager%tasks(i)%parent%node_index)%cancelled) then
          manager%tasks(i)%state = 'cancelled'
          manager%tasks(i)%error_code = 'AGENT_CANCELLED'
          manager%tasks(i)%result%output = ''
          manager%tasks(i)%result%steps = 0
          manager%tasks(i)%done = .true.
        end if
      end if
    end do
    outcome = 'cancelled'
  end function

  function contract04_delegation_call(manager, parent, unit, tool_name, action_value, &
      has_action) result(outcome)
    type(contract04_delegation_manager), intent(inout) :: manager
    type(contract04_parent), intent(in) :: parent
    character(*), intent(in) :: unit
    character(*), intent(in), optional :: tool_name
    type(action), intent(in), optional :: action_value
    logical, intent(in), optional :: has_action
    character(:), allocatable :: outcome, identity, name
    type(contract04_reservation_result) :: result
    name = ''
    if (present(tool_name)) name = tool_name
    manager%sequence = manager%sequence + 1
    identity = 'call-'//int_text(manager%sequence)
    if (present(action_value) .and. present(has_action)) then
      call contract04_delegation_reserve(manager, parent, unit, identity, result, &
        tool_name=name, action_value=action_value, has_action=has_action)
    else if (present(action_value)) then
      call contract04_delegation_reserve(manager, parent, unit, identity, result, &
        tool_name=name, action_value=action_value)
    else if (present(has_action)) then
      call contract04_delegation_reserve(manager, parent, unit, identity, result, &
        tool_name=name, has_action=has_action)
    else
      call contract04_delegation_reserve(manager, parent, unit, identity, result, &
        tool_name=name)
    end if
    if (result%outcome /= 'reserved') then
      outcome = result%outcome
      return
    end if
    outcome = contract04_delegation_dispatch(manager, identity)
  end function
end module praxo_contract04_delegation
