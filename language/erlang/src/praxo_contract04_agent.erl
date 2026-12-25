-module(praxo_contract04_agent).

-export([
    spec_version/0,
    version/0,
    new/1,
    new/2,
    set_scope/2,
    all_registered/1,
    allow_no_policy/2,
    allow_all_tools/2,
    run/3
]).

spec_version() ->
    <<"0.4.0">>.

version() ->
    praxo_models:sdk_version().

new(Model) ->
    praxo_candidate:new_options(Model).

new(Model, Extra) when is_map(Extra) ->
    maps:merge(praxo_candidate:new_options(Model), maps:remove(model, Extra)).

set_scope(Options, Scope) ->
    praxo_candidate:set_scope(Options, Scope).

all_registered(Options) ->
    praxo_candidate:all_registered_tools(Options).

allow_no_policy(Options, Value) ->
    praxo_candidate:allow_no_policy(Options, Value).

allow_all_tools(Options, Value) ->
    praxo_candidate:allow_all_tools(Options, Value).

run(Options, Session, Prompt) ->
    praxo_candidate:run(Options, Session, Prompt).
