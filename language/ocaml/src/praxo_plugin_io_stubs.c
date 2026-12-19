#include <caml/mlvalues.h>
#include <caml/memory.h>
#include <caml/fail.h>

#ifdef _WIN32
#include <caml/unixsupport.h>
#endif

CAMLprim value praxo_plugin_pipe_nonblocking(value descriptor)
{
    CAMLparam1(descriptor);
#ifdef _WIN32
    DWORD mode = PIPE_NOWAIT;
    if (Descr_kind_val(descriptor) != KIND_HANDLE ||
        !SetNamedPipeHandleState(Handle_val(descriptor), &mode, NULL, NULL))
        caml_failwith("plugin: cannot configure nonblocking input");
#else
    caml_failwith("plugin: Windows pipe operation on unsupported platform");
#endif
    CAMLreturn(Val_unit);
}

CAMLprim value praxo_plugin_pipe_write(value descriptor, value buffer,
                                      value offset, value length)
{
    CAMLparam4(descriptor, buffer, offset, length);
    intnat start = Long_val(offset);
    intnat count = Long_val(length);
    if (start < 0 || count < 0 || count > 4096 ||
        (uintnat)start > caml_string_length(buffer) ||
        (uintnat)count > caml_string_length(buffer) - (uintnat)start)
        caml_invalid_argument("plugin: invalid write bounds");
#ifdef _WIN32
    DWORD written = 0;
    if (Descr_kind_val(descriptor) != KIND_HANDLE)
        caml_failwith("plugin: invalid input handle");
    if (!WriteFile(Handle_val(descriptor), Bytes_val(buffer) + start,
                   (DWORD)count, &written, NULL)) {
        DWORD error = GetLastError();
        if (error == ERROR_NO_DATA || error == ERROR_PIPE_BUSY)
            CAMLreturn(Val_int(0));
        caml_failwith("plugin: input write failed");
    }
    CAMLreturn(Val_long(written));
#else
    caml_failwith("plugin: Windows pipe operation on unsupported platform");
    CAMLreturn(Val_int(0));
#endif
}
