module praxo_kelivela
  use praxo_types, only: sdk_error, tool_spec
  use praxo_json, only: json_document, parse_json, json_get, json_children, json_text
  use praxo_kelivela_types
  use praxo_kelivela_ops, only: kelivela_open, kelivela_attach, kelivela_read, &
    kelivela_write, kelivela_list, kelivela_delete, kelivela_execute, kelivela_close
  implicit none
  private
  public :: kelivela_response, kelivela_transport, kelivela_config, kelivela_session
  public :: kelivela_config_create, kelivela_open, kelivela_attach
  public :: kelivela_read, kelivela_write, kelivela_list, kelivela_delete
  public :: kelivela_execute, kelivela_close, kelivela_tool_specs, kelivela_invoke
contains
  subroutine kelivela_tool_specs(specs)
    type(tool_spec), allocatable, intent(out) :: specs(:)
    allocate(specs(5))
    specs(1)%name = 'fs.read'
    specs(1)%description = 'Read a UTF-8 file from the remote sandbox.'
    specs(2)%name = 'fs.write'
    specs(2)%description = 'Write a UTF-8 file in the remote sandbox.'
    specs(3)%name = 'fs.list'
    specs(3)%description = 'List files in a remote sandbox directory.'
    specs(4)%name = 'fs.delete'
    specs(4)%description = 'Delete a file or directory in the remote sandbox.'
    specs(5)%name = 'fs.execute'
    specs(5)%description = 'Execute a command in the remote sandbox.'
  end subroutine

  subroutine kelivela_invoke(session, name, arguments, output, error)
    type(kelivela_session), intent(in) :: session
    character(*), intent(in) :: name, arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    type(json_document) :: document
    type(sdk_error) :: parse_error
    character(:), allocatable :: path, content, cwd, timeout_text, data
    character(:), allocatable :: operation
    character(:), allocatable :: argv(:)
    integer :: i, argc, timeout_ms, node, max_length
    integer, allocatable :: children(:)
    logical :: recursive
    error%code = ''
    output = ''
    call parse_json(arguments, document, parse_error)
    if (parse_error%failed()) then
      call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
        'kelivela: arguments must be valid JSON')
      return
    end if
    path = json_text(document, json_get(document, 1, 'path'))
    select case (name)
    case ('fs.read')
      if (len_trim(path) == 0) then
        call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
          'kelivela: path is required')
        return
      end if
      call kelivela_read(session, path, data, error)
      if (error%failed()) return
      output = '{"path":'//kelivela_quote(path)//',"content":'// &
        kelivela_quote(data)//',"bytes":'//kelivela_integer_text(len(data))//'}'
    case ('fs.write')
      content = json_text(document, json_get(document, 1, 'content'))
      if (len_trim(path) == 0) then
        call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
          'kelivela: path is required')
        return
      end if
      call kelivela_write(session, path, content, output, error)
    case ('fs.list')
      call kelivela_list(session, path, data, error)
      if (error%failed()) return
      output = '{"entries":'//data//'}'
    case ('fs.delete')
      if (len_trim(path) == 0) then
        call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
          'kelivela: path is required')
        return
      end if
      recursive = json_text(document, json_get(document, 1, 'recursive')) == 'true'
      call kelivela_delete(session, path, recursive, error)
      if (error%failed()) return
      output = '{"path":'//kelivela_quote(path)//',"status":"deleted"}'
    case ('fs.execute')
      node = json_get(document, 1, 'command')
      if (node == 0) node = json_get(document, 1, 'argv')
      if (node == 0) then
        call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
          'kelivela: command is required')
        return
      end if
      children = json_children(document, node)
      argc = size(children)
      max_length = 1
      do i = 1, argc
        max_length = max(max_length, len(json_text(document, children(i))))
      end do
      allocate(character(len=max_length) :: argv(argc))
      do i = 1, argc
        argv(i) = json_text(document, children(i))
      end do
      cwd = json_text(document, json_get(document, 1, 'cwd'))
      timeout_text = json_text(document, json_get(document, 1, 'timeoutMs'))
      timeout_ms = 30000
      if (len_trim(timeout_text) > 0) read(timeout_text, *) timeout_ms
      call kelivela_execute(session, argv, argc, cwd, timeout_ms, operation, error)
      deallocate(argv)
      if (error%failed()) return
      call parse_json(operation, document, parse_error)
      if (parse_error%failed()) then
        call kelivela_set_error(error, 'KELIVELA_RESPONSE', &
          'kelivela: invalid response')
        return
      end if
      output = '{"exitCode":'// &
        kelivela_integer_text(json_real_int(document, &
          json_get(document, 1, 'exitCode')))// &
        ',"stdout":'//kelivela_quote(json_text(document, &
          json_get(document, 1, 'stdout')))// &
        ',"stderr":'//kelivela_quote(json_text(document, &
          json_get(document, 1, 'stderr')))//'}'
    case default
      call kelivela_set_error(error, 'KELIVELA_INVALID_ARGUMENT', &
        'kelivela: unknown tool')
    end select
  end subroutine

  function json_real_int(document, node) result(value)
    type(json_document), intent(in) :: document
    integer, intent(in) :: node
    integer :: value
    character(:), allocatable :: text
    value = 0
    text = json_text(document, node)
    if (len_trim(text) > 0) read(text, *) value
  end function
end module
