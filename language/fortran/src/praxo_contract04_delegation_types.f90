module praxo_contract04_delegation_types
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, action, run_result, session
  use praxo_interfaces, only: model, tool, policy
  use praxo_agent_types, only: agent_interrupt_hook
  implicit none
  private
  public :: contract04_parent, contract04_policy_ref, contract04_node
  public :: contract04_admission, contract04_reservation_result
  public :: contract04_frozen_tool, contract04_reservation
  public :: contract04_agent_hooks, contract04_task_record, contract04_task
  public :: contract04_launch_request, contract04_delegation_manager
  public :: C04_RESET_KEYS

  character(*), parameter :: C04_RESET_KEYS(6) = [character(13) :: &
    'depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'policy']

  type :: contract04_parent
    integer :: manager_id = 0
    integer :: node_index = 0
    integer :: depth = 0
    logical :: valid = .false.
  end type

  type :: contract04_policy_ref
    class(policy), pointer :: value => null()
  end type

  type :: contract04_node
    character(:), allocatable :: id
    integer :: parent_index = 0
    integer :: depth = 0
    character(:), allocatable :: tools(:)
    character(:), allocatable :: delegable(:)
    character(:), allocatable :: denied(:)
    logical :: policy_error = .false.
    logical :: cancelled = .false.
    type(contract04_policy_ref), allocatable :: policies(:)
  end type

  type :: contract04_admission
    character(:), allocatable :: outcome
    type(contract04_parent) :: parent
  end type

  type :: contract04_reservation_result
    character(:), allocatable :: outcome
    character(:), allocatable :: reservation_id
  end type

  type :: contract04_frozen_tool
    character(:), allocatable :: name
    class(tool), allocatable :: value
  end type

  type :: contract04_reservation
    logical :: active = .false.
    character(:), allocatable :: identity
    character(:), allocatable :: unit
    character(:), allocatable :: tool
    integer :: node_index = 0
    logical :: has_action = .false.
    type(action) :: action_value
  end type

  type :: contract04_agent_hooks
    character(:), allocatable :: interrupt_on(:)
    procedure(agent_interrupt_hook), pointer, nopass :: on_interrupt => null()
    class(*), pointer :: interrupt_ctx => null()
  end type

  type :: contract04_task_record
    logical :: active = .false.
    logical :: done = .false.
    character(:), allocatable :: state
    type(contract04_parent) :: parent
    class(model), pointer :: provider => null()
    type(session) :: run_session
    character(:), allocatable :: prompt
    type(contract04_agent_hooks) :: hooks
    type(run_result) :: result
    character(:), allocatable :: error_code
  end type

  type :: contract04_task
    integer :: manager_id = 0
    integer :: index = 0
    logical :: valid = .false.
  end type

  type :: contract04_launch_request
    logical :: depth = .false.
    logical :: max_depth = .false.
    logical :: limits = .false.
    logical :: ledger = .false.
    logical :: allow_no_policy = .false.
    logical :: policy = .false.
  end type

  type :: contract04_delegation_manager
    integer :: id = 0
    integer :: max_depth = 0
    integer(int64) :: limits(3) = 0_int64
    integer(int64) :: consumed(3) = 0_int64
    integer(int64) :: effects = 0_int64
    logical :: paused = .false.
    integer :: sequence = 0
    type(contract04_node), allocatable :: nodes(:)
    type(contract04_reservation), allocatable :: reservations(:)
    character(:), allocatable :: used_ids(:)
    type(contract04_frozen_tool), allocatable :: frozen_tools(:)
    type(contract04_task_record), allocatable :: tasks(:)
  end type
end module
