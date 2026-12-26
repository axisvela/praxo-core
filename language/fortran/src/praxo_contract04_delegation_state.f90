module praxo_contract04_delegation_state
  use iso_fortran_env, only: int64
  use praxo_types, only: action, decision
  use praxo_interfaces, only: policy
  use praxo_contract04_delegation_types
  use praxo_contract04_delegation_util, only: in_list, string_val, contract04_unit_index
  implicit none
  private
  public :: make_parent, node_owned, identity_exists, reservation_available
  public :: authorize_node, used_identity, find_reservation, descendant_of
contains
  function make_parent(manager, index) result(parent)
    type(contract04_delegation_manager), intent(in) :: manager
    integer, intent(in) :: index
    type(contract04_parent) :: parent
    parent%manager_id = manager%id
    parent%node_index = index
    parent%valid = index >= 1 .and. index <= size(manager%nodes)
    parent%depth = 0
    if (parent%valid) parent%depth = manager%nodes(index)%depth
  end function

  logical function node_owned(manager, parent) result(owned)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_parent), intent(in) :: parent
    owned = parent%valid .and. parent%manager_id == manager%id .and. &
      parent%node_index >= 1 .and. parent%node_index <= size(manager%nodes)
  end function

  logical function identity_exists(manager, identity) result(found)
    type(contract04_delegation_manager), intent(in) :: manager
    character(*), intent(in) :: identity
    integer :: i
    found = .false.
    do i = 1, size(manager%nodes)
      if (manager%nodes(i)%id == identity) then
        found = .true.
        return
      end if
    end do
  end function

  logical function reservation_available(manager, unit_index) result(available)
    type(contract04_delegation_manager), intent(in) :: manager
    integer, intent(in) :: unit_index
    integer(int64) :: held
    integer :: i
    held = 0_int64
    do i = 1, size(manager%reservations)
      if (.not. manager%reservations(i)%active) cycle
      if (contract04_unit_index(manager%reservations(i)%unit) == unit_index) held = held + 1_int64
    end do
    available = manager%consumed(unit_index) + held < manager%limits(unit_index)
  end function

  function authorize_node(manager, parent, unit, tool_name, action_value, has_action) result(outcome)
    type(contract04_delegation_manager), intent(in) :: manager
    type(contract04_parent), intent(in) :: parent
    character(*), intent(in) :: unit, tool_name
    type(action), intent(in), optional :: action_value
    logical, intent(in), optional :: has_action
    character(:), allocatable :: outcome
    type(action) :: pa
    type(decision) :: verdict
    integer :: i, unit_idx
    logical :: use_action
    outcome = 'allowed'
    if (.not. node_owned(manager, parent)) then
      outcome = 'parent-denied'
      return
    end if
    if (manager%nodes(parent%node_index)%cancelled) then
      outcome = 'cancelled'
      return
    end if
    unit_idx = contract04_unit_index(unit)
    if (unit_idx /= 2 .and. unit_idx /= 3) then
      outcome = 'unit-denied'
      return
    end if
    if (unit == 'toolCalls') then
      if (.not. in_list(tool_name, manager%nodes(parent%node_index)%tools)) then
        outcome = 'scope-denied'
        return
      end if
    end if
    if (manager%nodes(parent%node_index)%policy_error) then
      outcome = 'policy-error'
      return
    end if
    if (unit == 'toolCalls') then
      if (in_list(tool_name, manager%nodes(parent%node_index)%denied)) then
        outcome = 'policy-denied'
        return
      end if
    end if
    use_action = .false.
    if (present(has_action)) use_action = has_action
    do i = 1, size(manager%nodes(parent%node_index)%policies)
      if (.not. associated(manager%nodes(parent%node_index)%policies(i)%value)) cycle
      pa%kind = 'model.generate'
      if (unit == 'toolCalls') pa%kind = 'tool.invoke'
      pa%session_id = ''
      pa%tool_name = tool_name
      pa%arguments = '{}'
      if (use_action .and. present(action_value)) then
        if (len_trim(string_val(action_value%kind)) > 0) pa%kind = action_value%kind
        pa%session_id = string_val(action_value%session_id)
        if (len_trim(tool_name) == 0) pa%tool_name = string_val(action_value%tool_name)
        if (allocated(action_value%arguments)) pa%arguments = action_value%arguments
      end if
      verdict = manager%nodes(parent%node_index)%policies(i)%value%check(pa)
      if (.not. verdict%allowed) then
        if (string_val(verdict%reason) == 'POLICY_ERROR') then
          outcome = 'policy-error'
        else
          outcome = 'policy-denied'
        end if
        return
      end if
    end do
  end function

  logical function used_identity(manager, identity) result(found)
    type(contract04_delegation_manager), intent(in) :: manager
    character(*), intent(in) :: identity
    found = in_list(identity, manager%used_ids)
  end function

  integer function find_reservation(manager, identity, active_only) result(index)
    type(contract04_delegation_manager), intent(in) :: manager
    character(*), intent(in) :: identity
    logical, intent(in) :: active_only
    integer :: i
    index = 0
    do i = 1, size(manager%reservations)
      if (manager%reservations(i)%identity /= identity) cycle
      if (active_only .and. .not. manager%reservations(i)%active) cycle
      index = i
      return
    end do
  end function

  logical function descendant_of(manager, index, ancestor) result(matches)
    type(contract04_delegation_manager), intent(in) :: manager
    integer, intent(in) :: index, ancestor
    integer :: current
    matches = .false.
    current = index
    do while (current >= 1 .and. current <= size(manager%nodes))
      if (current == ancestor) then
        matches = .true.
        return
      end if
      if (manager%nodes(current)%parent_index == current) exit
      current = manager%nodes(current)%parent_index
      if (current <= 0) exit
    end do
  end function
end module praxo_contract04_delegation_state
