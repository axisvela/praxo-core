external nonblocking : Unix.file_descr -> unit = "praxo_plugin_pipe_nonblocking"
external write : Unix.file_descr -> bytes -> int -> int -> int = "praxo_plugin_pipe_write"

let () =
  if Sys.win32 then begin
    let reader, writer = Unix.pipe () in
    Fun.protect
      ~finally:(fun () -> Unix.close reader; Unix.close writer)
      (fun () ->
        nonblocking writer;
        let hello = Bytes.of_string "hello" in
        assert (write writer hello 0 5 = 5);
        let received = Bytes.create 5 in
        assert (Unix.read reader received 0 5 = 5);
        assert (received = hello);
        let data = Bytes.make 4096 'x' in
        let started = Unix.gettimeofday () in
        let rec fill remaining =
          assert (Unix.gettimeofday () -. started < 2.0);
          assert (remaining > 0);
          let count = write writer data 0 (Bytes.length data) in
          assert (count >= 0 && count <= Bytes.length data);
          if count <> 0 then fill (remaining - 1)
        in
        fill 1024);
    print_endline "Windows pipe I/O tests passed"
  end else
    print_endline "Windows pipe I/O test not applicable"
