-module(praxo_execution_correlation).

-export([current/0]).

-include("praxo_correlation.hrl").

current() ->
    get(?PRAXO_CORRELATION_KEY).
