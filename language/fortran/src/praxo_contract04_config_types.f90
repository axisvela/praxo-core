module praxo_contract04_config_types
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error
  use praxo_interfaces, only: model, tool, policy, registry
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_error
  implicit none
  private
  public :: contract04_model_hints, contract04_mcp_server_binding, contract04_mcp_plan
  public :: contract04_extension_plan, contract04_extension_installer
  public :: contract04_bindings, contract04_report, contract04_cleanup_entry
  public :: contract04_assembly_handle
  public :: c04_mcp_open_proc, c04_mcp_close_proc, c04_mcp_plan_proc
  public :: c04_extension_plan_proc, c04_extension_verify_proc
  public :: c04_extension_install_proc, c04_extension_activate_proc
  public :: c04_extension_cleanup_proc
  public :: c04_bind_model_proc, c04_bind_tool_proc, c04_bind_policy_proc
  public :: c04_supports_capability_proc, c04_supports_extension_proc
  public :: C04_CLEANUP_MCP, C04_CLEANUP_EXTENSION

  integer, parameter :: C04_CLEANUP_MCP = 1
  integer, parameter :: C04_CLEANUP_EXTENSION = 2

  type :: contract04_model_hints
    character(:), allocatable :: base_url
    character(:), allocatable :: credential_env
    integer(int64) :: timeout_ms = 0
  end type

  type :: contract04_mcp_server_binding
    character(:), allocatable :: id
    character(:), allocatable :: binding
    character(:), allocatable :: capabilities(:)
    logical :: borrowed = .false.
    integer :: handle = 0
  end type

  abstract interface
    subroutine c04_mcp_open_proc(ctx, handle, error)
      import :: sdk_error
      class(*), pointer, intent(in) :: ctx
      integer, intent(out) :: handle
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_mcp_close_proc(ctx, handle, error)
      import :: sdk_error
      class(*), pointer, intent(in) :: ctx
      integer, intent(in) :: handle
      type(sdk_error), intent(out) :: error
    end subroutine
  end interface

  type :: contract04_mcp_plan
    type(contract04_mcp_server_binding) :: binding
    procedure(c04_mcp_open_proc), pointer, nopass :: open => null()
    class(*), pointer :: open_ctx => null()
    procedure(c04_mcp_close_proc), pointer, nopass :: close => null()
    class(*), pointer :: close_ctx => null()
  end type

  type :: contract04_extension_plan
    character(:), allocatable :: id
    character(:), allocatable :: version
    character(:), allocatable :: digest
  end type

  abstract interface
    subroutine c04_extension_plan_proc(ctx, id, config_json, plan, error)
      import :: sdk_error, contract04_extension_plan
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: id, config_json
      type(contract04_extension_plan), intent(out) :: plan
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_extension_verify_proc(ctx, plan, verified, error)
      import :: sdk_error, contract04_extension_plan
      class(*), pointer, intent(in) :: ctx
      type(contract04_extension_plan), intent(in) :: plan
      logical, intent(out) :: verified
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_extension_install_proc(ctx, plan, handle, error)
      import :: sdk_error, contract04_extension_plan
      class(*), pointer, intent(in) :: ctx
      type(contract04_extension_plan), intent(in) :: plan
      integer, intent(out) :: handle
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_extension_activate_proc(ctx, handle, error)
      import :: sdk_error
      class(*), pointer, intent(in) :: ctx
      integer, intent(in) :: handle
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_extension_cleanup_proc(ctx, handle, error)
      import :: sdk_error
      class(*), pointer, intent(in) :: ctx
      integer, intent(in) :: handle
      type(sdk_error), intent(out) :: error
    end subroutine
  end interface

  type :: contract04_extension_installer
    class(*), pointer :: ctx => null()
    procedure(c04_extension_plan_proc), pointer, nopass :: plan => null()
    procedure(c04_extension_verify_proc), pointer, nopass :: verify => null()
    procedure(c04_extension_install_proc), pointer, nopass :: install => null()
    procedure(c04_extension_activate_proc), pointer, nopass :: activate => null()
    procedure(c04_extension_cleanup_proc), pointer, nopass :: cleanup => null()
  end type

  abstract interface
    subroutine c04_bind_model_proc(ctx, adapter, model_name, hints, bound, error)
      import :: sdk_error, contract04_model_hints, model
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: adapter, model_name
      type(contract04_model_hints), intent(in) :: hints
      class(model), pointer, intent(out) :: bound
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_bind_tool_proc(ctx, name, binding, bound, error)
      import :: sdk_error, tool
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: name, binding
      class(tool), pointer, intent(out) :: bound
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_bind_policy_proc(ctx, binding, bound, error)
      import :: sdk_error, policy
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: binding
      class(policy), pointer, intent(out) :: bound
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_supports_capability_proc(ctx, name, supported)
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: name
      logical, intent(out) :: supported
    end subroutine
    subroutine c04_mcp_plan_proc(ctx, id, binding, plan, error)
      import :: sdk_error, contract04_mcp_plan
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: id, binding
      type(contract04_mcp_plan), intent(out) :: plan
      type(sdk_error), intent(out) :: error
    end subroutine
    subroutine c04_supports_extension_proc(ctx, id, supported)
      class(*), pointer, intent(in) :: ctx
      character(*), intent(in) :: id
      logical, intent(out) :: supported
    end subroutine
  end interface

  type :: contract04_bindings
    class(*), pointer :: ctx => null()
    procedure(c04_bind_model_proc), pointer, nopass :: model => null()
    procedure(c04_bind_tool_proc), pointer, nopass :: tool => null()
    procedure(c04_bind_policy_proc), pointer, nopass :: policy => null()
    procedure(c04_supports_capability_proc), pointer, nopass :: supports_capability => null()
    character(:), allocatable :: capabilities(:)
    procedure(c04_mcp_plan_proc), pointer, nopass :: mcp_planner => null()
    procedure(c04_supports_extension_proc), pointer, nopass :: supports_extension => null()
    type(contract04_extension_installer) :: extensions
  end type

  type :: contract04_report
    character(:), allocatable :: revision
    character(:), allocatable :: extensions(:)
    character(:), allocatable :: skipped_extensions(:)
    character(:), allocatable :: mcp_servers(:)
    character(:), allocatable :: skipped_mcp_servers(:)
  end type

  type :: contract04_cleanup_entry
    integer :: kind = 0
    logical :: active = .false.
    logical :: attempted = .false.
    logical :: has_resource = .false.
    logical :: forced_incomplete = .false.
    integer :: handle = 0
    character(:), allocatable :: path_label
    type(contract04_mcp_plan) :: mcp
    type(contract04_extension_installer) :: installer
    type(contract04_extension_plan) :: ext_plan
  end type

  type :: contract04_assembly_handle
    logical :: assembled = .false.
    logical :: closed = .false.
    logical :: require_policy = .false.
    integer :: max_steps = 8
    integer :: cleanup_timeout_ms = 1000
    class(model), pointer :: model => null()
    class(policy), pointer :: gate => null()
    type(registry), pointer :: tools => null()
    character(:), allocatable :: scope(:)
    character(:), allocatable :: definition_digest
    type(contract04_report) :: report
    type(contract04_cleanup_entry), allocatable :: cleanup_entries(:)
    logical :: cleanup_done = .false.
    type(contract04_diagnostic), allocatable :: cleanup_cache(:)
  end type
end module
