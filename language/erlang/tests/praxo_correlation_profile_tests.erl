-module(praxo_correlation_profile_tests).

-export([run/0]).

run() ->
    Directory = filename:join(["..", "..", "spec", "contract-0.5.0"]),
    Total = run_vectors(Directory),
    Scenarios = praxo_correlation_cor_tests:run(Directory),
    io:format("erlang correlation profile tests passed (~p vectors, ~p cor scenarios)~n",
              [Total, Scenarios]).

run_vectors(Directory) ->
    lists:foldl(
        fun(Name, Total) ->
            Path = filename:join(Directory, Name),
            {ok, Content} = file:read_file(Path),
            {ok, Fixture} = praxo_json:parse(Content),
            <<"0.5.0">> = maps:get(<<"specVersion">>, Fixture),
            Cases = maps:get(<<"cases">>, Fixture),
            true = is_list(Cases) andalso Cases =/= [],
            lists:foreach(
                fun(Case) ->
                    Actual = execute_case(Case),
                    Expected = maps:get(<<"expect">>, Case),
                    case praxo_json:equals(Actual, Expected) of
                        true -> ok;
                        false ->
                            erlang:error({vector_failed, Name, maps:get(<<"id">>, Case),
                                          Expected, Actual})
                    end
                end,
                Cases
            ),
            Total + length(Cases)
        end,
        0,
        ["correlation.json", "propagation.json", "mapping.json"]
    ).

execute_case(Case) ->
    Op = maps:get(<<"op">>, Case),
    Data = maps:get(<<"input">>, Case),
    Outcome = try
        dispatch(Op, Data)
    catch
        error:{praxo_correlation_error, ErrorCode, _Detail} -> {error, ErrorCode}
    end,
    case Outcome of
        {ok, Value} -> #{<<"ok">> => true, <<"result">> => Value};
        {error, Code} -> #{<<"ok">> => false, <<"code">> => Code}
    end.

dispatch(<<"validate">>, Data) ->
    M = praxo_execution_correlation,
    M:validate_snapshot(maps:get(<<"snapshot">>, Data, undefined),
                        maps:get(<<"untrusted">>, Data, false));
dispatch(<<"start_run">>, Data) ->
    M = praxo_execution_correlation,
    M:start_run(
        maps:get(<<"parent">>, Data, undefined),
        maps:get(<<"run_id">>, Data, undefined),
        maps:get(<<"session_id">>, Data, undefined),
        maps:get(<<"host">>, Data, #{})
    );
dispatch(<<"start_action">>, Data) ->
    M = praxo_execution_correlation,
    M:start_action(maps:get(<<"snapshot">>, Data, undefined),
                   maps:get(<<"action_id">>, Data, undefined));
dispatch(<<"start_attempt">>, Data) ->
    M = praxo_execution_correlation,
    M:start_attempt(maps:get(<<"snapshot">>, Data, undefined),
                    maps:get(<<"attempt_id">>, Data, undefined));
dispatch(<<"authorize_retry">>, Data) ->
    praxo_execution_correlation:authorize_retry(Data);
dispatch(<<"resume_run">>, Data) ->
    M = praxo_execution_correlation,
    M:resume_run(
        maps:get(<<"previous">>, Data, undefined),
        maps:get(<<"new_run_id">>, Data, undefined),
        maps:get(<<"checkpoint_ref">>, Data, undefined),
        maps:get(<<"relation">>, Data, <<"resume-of">>),
        maps:get(<<"host_scope_ref">>, Data, undefined)
    );
dispatch(<<"add_causal_link">>, Data) ->
    M = praxo_execution_correlation,
    M:add_causal_link(maps:get(<<"snapshot">>, Data, undefined),
                      maps:get(<<"link">>, Data, undefined),
                      maps:get(<<"untrusted">>, Data, false));
dispatch(<<"add_domain_ref">>, Data) ->
    M = praxo_execution_correlation,
    M:add_domain_ref(maps:get(<<"snapshot">>, Data, undefined),
                     maps:get(<<"ref">>, Data, undefined),
                     maps:get(<<"untrusted">>, Data, false));
dispatch(<<"resolve_context">>, Data) ->
    M = praxo_execution_correlation,
    M:resolve_context(maps:get(<<"explicit">>, Data, undefined),
                      maps:get(<<"ambient">>, Data, undefined),
                      maps:get(<<"untrusted_explicit">>, Data, false));
dispatch(<<"project">>, Data) ->
    M = praxo_execution_correlation,
    M:project(maps:get(<<"snapshot">>, Data, undefined),
              maps:get(<<"include_scope_ref">>, Data, false) =:= true,
              maps:get(<<"include_domain_refs">>, Data, false) =:= true);
dispatch(<<"validate_traceparent">>, Data) ->
    praxo_execution_correlation:validate_traceparent(Data);
dispatch(<<"validate_tracestate">>, Data) ->
    praxo_execution_correlation:validate_tracestate(Data);
dispatch(<<"encode_observation">>, Data) ->
    praxo_execution_correlation:encode_observation(Data);
dispatch(<<"decode_observation">>, Data) ->
    praxo_execution_correlation:decode_observation(Data);
dispatch(<<"encode_envelope">>, Data) ->
    praxo_execution_correlation:encode_envelope(maps:get(<<"snapshot">>, Data, undefined));
dispatch(<<"decode_envelope">>, Data) ->
    praxo_execution_correlation:decode_envelope(Data);
dispatch(<<"encode_worker">>, Data) ->
    praxo_execution_correlation:encode_worker(maps:get(<<"snapshot">>, Data, undefined));
dispatch(<<"decode_worker">>, Data) ->
    praxo_execution_correlation:decode_worker(maps:get(<<"payload">>, Data, undefined));
dispatch(<<"encode_mcp_meta">>, Data) ->
    praxo_execution_correlation:encode_mcp_meta(maps:get(<<"snapshot">>, Data, undefined));
dispatch(<<"decode_mcp_meta">>, Data) ->
    praxo_execution_correlation:decode_mcp_meta(Data);
dispatch(<<"adopt_worker_context">>, Data) ->
    M = praxo_execution_correlation,
    M:adopt_worker_context(
        maps:get(<<"payload">>, Data, undefined),
        maps:get(<<"local_run_id">>, Data, undefined),
        maps:get(<<"session_id">>, Data, undefined),
        maps:get(<<"host_scope_ref">>, Data, undefined)
    );
dispatch(<<"adopt_mcp_context">>, Data) ->
    M = praxo_execution_correlation,
    M:adopt_mcp_context(
        maps:get(<<"meta">>, Data, undefined),
        maps:get(<<"local_run_id">>, Data, undefined),
        maps:get(<<"session_id">>, Data, undefined),
        maps:get(<<"host_scope_ref">>, Data, undefined)
    );
dispatch(<<"map_ref">>, Data) ->
    praxo_execution_correlation:map_ref(
        maps:get(<<"product">>, Data, undefined),
        maps:get(<<"kind">>, Data, undefined),
        maps:get(<<"record">>, Data, undefined),
        maps:get(<<"trusted">>, Data, false)
    );
dispatch(<<"map_nomivela_evidence">>, Data) ->
    praxo_execution_correlation:map_nomivela_evidence(maps:get(<<"record">>, Data, undefined));
dispatch(<<"map_eidovela_context">>, Data) ->
    praxo_execution_correlation:map_eidovela_context(
        maps:get(<<"record">>, Data, undefined),
        maps:get(<<"profile">>, Data, undefined)
    );
dispatch(<<"map_symbivela_record">>, Data) ->
    praxo_execution_correlation:map_symbivela_record(maps:get(<<"record">>, Data, undefined));
dispatch(<<"map_rheovela_record">>, Data) ->
    praxo_execution_correlation:map_rheovela_record(maps:get(<<"record">>, Data, undefined));
dispatch(<<"map_aegivela_record">>, Data) ->
    praxo_execution_correlation:map_aegivela_record(maps:get(<<"record">>, Data, undefined));
dispatch(<<"map_harmovela_envelope">>, Data) ->
    praxo_execution_correlation:map_harmovela_envelope(maps:get(<<"record">>, Data, undefined));
dispatch(<<"map_ontovela_assertion">>, Data) ->
    praxo_execution_correlation:map_ontovela_assertion(maps:get(<<"record">>, Data, undefined));
dispatch(<<"map_ontovela_effect">>, Data) ->
    praxo_execution_correlation:map_ontovela_effect(maps:get(<<"record">>, Data, undefined));
dispatch(<<"map_kelivela_record">>, Data) ->
    praxo_execution_correlation:map_kelivela_record(maps:get(<<"record">>, Data, undefined));
dispatch(Op, _Data) ->
    erlang:error({unknown_vector_op, Op}).
