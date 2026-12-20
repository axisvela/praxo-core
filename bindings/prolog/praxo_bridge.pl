:- module(praxo_bridge, [main/0]).

:- initialization(main, main).

main :-
    current_prolog_flag(argv, Arguments),
    command(Command, CommandArguments),
    append(CommandArguments, Arguments, AllArguments),
    catch(
        run_bridge(Command, AllArguments, Code),
        Error,
        ( format(user_error, "Cannot start praxo-bridge: ~w~n", [Error]),
          Code = 1
        )
    ),
    halt(Code).

command(Command, Arguments) :-
    ( catch(getenv('PRAXO_BRIDGE_BIN', Binary), _, fail),
      Binary \== ''
    ->
        Command = Binary,
        Arguments = []
    ;
        Command = path(go),
        Arguments = ['-C', 'language/go', 'run', './cmd/praxo-bridge']
    ).

run_bridge(Command, Arguments, Code) :-
    process_create(
        Command,
        Arguments,
        [ stdin(pipe(Input)),
          stdout(pipe(Output)),
          stderr(pipe(Diagnostics)),
          process(Pid)
        ]
    ),
    set_stream(Input, encoding(utf8)),
    set_stream(Output, encoding(utf8)),
    set_stream(Diagnostics, encoding(utf8)),
    set_stream(user_input, encoding(utf8)),
    set_stream(user_output, encoding(utf8)),
    set_stream(user_error, encoding(utf8)),
    read_all(user_input, Payload),
    format(Input, "~s", [Payload]),
    flush_output(Input),
    close(Input),
    forward(Output, user_output),
    close(Output),
    forward(Diagnostics, user_error),
    close(Diagnostics),
    process_wait(Pid, Status),
    status_code(Status, Code).

forward(Stream, Out) :-
    read_line_to_string(Stream, Line),
    ( Line == end_of_file
    -> true
    ;  format(Out, "~s~n", [Line]),
       flush_output(Out),
       forward(Stream, Out)
    ).

read_all(Stream, String) :-
    read_codes(Stream, [], Reversed),
    reverse(Reversed, Codes),
    string_codes(String, Codes).

read_codes(Stream, Accumulator, Codes) :-
    get_char(Stream, Character),
    ( Character == end_of_file
    -> Codes = Accumulator
    ;  read_codes(Stream, [Character | Accumulator], Codes)
    ).

status_code(exit(Code), Code) :-
    !.
status_code(_, 1).
