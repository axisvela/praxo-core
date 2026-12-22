-module(praxo_otel_metrics).
-export([new/0, new/1, new/2, record_failure/2]).

new() ->
    new(<<"http://127.0.0.1:4318/v1/metrics">>, #{}).

new(Endpoint) ->
    new(Endpoint, #{}).

new(Endpoint, Options) ->
    EndpointBin = praxo_util:to_bin(Endpoint),
    EffectiveEndpoint =
        case EndpointBin of
            <<>> -> <<"http://127.0.0.1:4318/v1/metrics">>;
            _ -> EndpointBin
        end,
    Service = praxo_util:to_bin(maps:get(service_name, Options, <<"praxo-core">>)),
    EffectiveService =
        case Service of
            <<>> -> <<"praxo-core">>;
            _ -> Service
        end,
    #{
        endpoint => EffectiveEndpoint,
        service_name => EffectiveService,
        transport => maps:get(transport, Options, undefined),
        clock => maps:get(clock, Options, undefined),
        timeout => maps:get(timeout, Options, 10000)
    }.

record_failure(Metrics, Labels) ->
    Bounded = praxo_candidate:metric_labels(normalize_labels(Labels)),
    Nanos = timestamp(Metrics),
    Stamp = integer_to_binary(Nanos),
    Attributes = [
        attribute(<<"code">>, maps:get(code, Bounded)),
        attribute(<<"category">>, maps:get(category, Bounded)),
        attribute(<<"operation">>, maps:get(operation, Bounded))
    ],
    Point = #{
        <<"attributes">> => Attributes,
        <<"startTimeUnixNano">> => Stamp,
        <<"timeUnixNano">> => Stamp,
        <<"asInt">> => <<"1">>
    },
    Metric = #{
        <<"name">> => <<"praxo.execution.failures">>,
        <<"description">> => <<"Execution failures with bounded classification labels">>,
        <<"unit">> => <<"{failure}">>,
        <<"sum">> => #{
            <<"dataPoints">> => [Point],
            <<"aggregationTemporality">> => 2,
            <<"isMonotonic">> => true
        }
    },
    Payload = #{
        <<"resourceMetrics">> => [
            #{
                <<"resource">> => #{
                    <<"attributes">> => [
                        attribute(<<"service.name">>, maps:get(service_name, Metrics))
                    ]
                },
                <<"scopeMetrics">> => [
                    #{
                        <<"scope">> => #{<<"name">> => <<"praxo-core">>},
                        <<"metrics">> => [Metric]
                    }
                ]
            }
        ]
    },
    Body = praxo_json:encode(Payload),
    Headers = [{"content-type", "application/json"}],
    Result =
        case maps:get(transport, Metrics) of
            undefined -> post(Metrics, Body, Headers);
            Transport -> Transport(maps:get(endpoint, Metrics), Body, Headers)
        end,
    case Result of
        {ok, Status, _} when Status >= 200, Status < 300 ->
            ok;
        {ok, Status, ResponseBody} ->
            {error, <<"OTEL_HTTP">>, #{
                status => Status,
                body => bounded(ResponseBody)
            }};
        {error, Reason} ->
            {error, <<"OTEL_HTTP">>, #{reason => Reason}}
    end.

normalize_labels(Labels) when is_map(Labels) ->
    maps:from_list([
        {normalize_label_key(Key), Value}
        || {Key, Value} <- maps:to_list(Labels)
    ]);
normalize_labels(Labels) ->
    Labels.

normalize_label_key(<<"code">>) -> code;
normalize_label_key(<<"category">>) -> category;
normalize_label_key(<<"operation">>) -> operation;
normalize_label_key(Key) -> Key.

attribute(Key, Value) ->
    #{<<"key">> => Key, <<"value">> => #{<<"stringValue">> => Value}}.

timestamp(Metrics) ->
    case maps:get(clock, Metrics) of
        undefined -> erlang:system_time(nanosecond);
        Clock -> Clock()
    end.

post(Metrics, Body, Headers) ->
    _ = application:ensure_all_started(inets),
    Url = binary_to_list(maps:get(endpoint, Metrics)),
    Request = {Url, Headers, "application/json", binary_to_list(Body)},
    HttpOptions = [
        {timeout, maps:get(timeout, Metrics)},
        {connect_timeout, maps:get(timeout, Metrics)},
        {autoredirect, false}
    ],
    Options = [{body_format, binary}, {max_body_size, 16 * 1024 * 1024}],
    case httpc:request(post, Request, HttpOptions, Options) of
        {ok, {{_, Status, _}, _, ResponseBody}} ->
            {ok, Status, ResponseBody};
        {error, Reason} ->
            {error, Reason}
    end.

bounded(Bin) when is_binary(Bin), byte_size(Bin) > 512 ->
    binary:part(Bin, 0, 512);
bounded(Bin) when is_binary(Bin) ->
    Bin;
bounded(Other) ->
    bounded(praxo_util:to_bin(Other)).
