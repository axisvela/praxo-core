# OpenTelemetry 事件 Sink

这是原生 OpenTelemetry 事件 sink 的共享映射。它属于可选适配器契约，不是新的
Core wire 状态机、采样器、Collector 或投递保证。

## 边界

- 每个 Core Event 映射为一个 OTLP span，名称为 `praxo.<event.type>`。
- Sink 可以使用 OpenTelemetry SDK，也可以通过调用方提供的 transport 发送
  OTLP/HTTP JSON。Core 不依赖 OpenTelemetry SDK。
- Event data 默认不导出；调用方可以显式 allowlist 单个 key。
- Session/run 关联标识默认不导出；调用方只有在遥测后端可信且标识不透明时，才可
  显式启用对应 include correlation 选项。metric labels 仍只允许有界的 `code`、
  `category`、`operation`，原始消息和关联标识永不作为 metric label。
- trace/span 标识是单向哈希；默认导出属性不嵌入原始事件数据、消息或关联标识。

## OTLP/HTTP JSON

使用 `POST {endpoint}`，`content-type: application/json`。典型端点为
`http://127.0.0.1:4318/v1/traces`。

```json
{
  "resourceSpans": [
    {
      "resource": {
        "attributes": [
          {"key": "service.name", "value": {"stringValue": "praxo-core"}}
        ]
      },
      "scopeSpans": [
        {
          "scope": {"name": "praxo-core"},
          "spans": [
            {
              "traceId": "0123456789abcdef0123456789abcdef",
              "spanId": "0123456789abcdef",
              "name": "praxo.tool.call",
              "kind": 1,
              "startTimeUnixNano": "1794294000000000000",
              "endTimeUnixNano": "1794294000000000000",
              "attributes": [
                {"key": "praxo.event.type", "value": {"stringValue": "tool.call"}},
                {"key": "praxo.event.at", "value": {"stringValue": "2026-11-10T07:00:00Z"}}
              ]
            }
          ]
        }
      ]
    }
  ]
}
```

- 标识符使用十六进制字符串：`traceId` 16 字节，`spanId` 8 字节。
- `startTimeUnixNano` 和 `endTimeUnixNano` 是 Unix 纳秒。一个 span 表示一个
  event，不表示完整 run 的持续时间。
- 空 session/run 标识和零时间戳会被省略；关联标识默认省略，只有显式启用才导出。
- 允许的 data key 会变成 `praxo.event.data.<key>` 字符串属性。选择 key 不会
  自动脱敏。

## Metrics 投影

`OtelMetrics` / `Metrics` 仅使用有界的 `code`、`category`、`operation` 标签记录
执行失败。标签在记录任何指标前通过 OBS-01 相同的 allowlist 校验；原始消息、cause、
arguments、tool 名称、URL、session ID、run ID 及其他关联标识都会被拒绝。校验失败
不得产生 transport 请求或指标记录。

- Go 通过 OpenTelemetry metric SDK 使用 `metric.MeterProvider` 递增
  `praxo.execution.failures`；缺少 meter 时返回 `otel: meter provider is required`。
- transport-seam 实现向配置的 metrics endpoint（默认
  `http://127.0.0.1:4318/v1/metrics`）发送 OTLP/HTTP JSON，包含一个单调 sum 数据点、
  `asInt: "1"` 和上述有界标签，并沿用 trace sink 的响应预算、超时和拒绝重定向规则。
- 非 2xx 响应返回包含状态和有界响应 body 的错误。除 Go 外，metrics 投影不要求
  OpenTelemetry SDK。

## Transport Seam

没有 OpenTelemetry SDK 的实现可以接受调用方提供的 transport，参数包含 HTTP
method、URL、headers 和 body。Transport 返回状态码和有界响应 body。2xx 为成功；
其他状态返回包含状态码和有界 body 的错误。



## 生命周期观测模式

上述逐事件 span 投影仍是旧事件 sink 契约。0.5.0 profile 另定义显式 `lifecycle-v1` 观测模式。Go 参考实现通过 `adapters/otel.NewLifecycle` 消费 Core 生命周期观测钩子实现；Core 只发出钩子，不导入适配器代码。

- Span：`agent.run`、`policy.evaluate`、`model.generate`、`model.attempt`、`tool.invoke`、`tool.attempt`，具备真实起止时间与嵌套父子拓扑。
- `LifecycleOptions.Links` 为异步、fan-in、恢复边提供 W3C span links，不伪造单一父节点。
- Outcome 按 0.5.0 profile 映射：completed 为 `Ok`，policy-denied/unknown 为 `Unset` 并带 `praxo.outcome`，failed/timeout/cancelled 为 `Error` 且只带受限错误码。
- 生命周期指标为 `praxo.execution.runs`、`praxo.execution.run.duration`、`praxo.execution.attempts`；生命周期模式不重复记录旧 `praxo.execution.failures` 指标。
- 默认不导出 correlation 标识；不采集 prompt、arguments、output、grant、approval token、凭证或 provider body。
- `NewW3CPropagator` 处理严格 W3C `traceparent`/`tracestate`；默认忽略 baggage，非法 header 失败关闭。
- Go 测试包含本地回环 OTLP/HTTP 接收端并解码导出 protobuf，验证 trace/span/parent ID、时长、links、状态与隐私默认值（COR-13 本地范围）；真实外部 collector 未运行。
- Python、TypeScript、Java、Rust 及其他 Core 实现目前仍只有逐事件投影 sink，其生命周期适配器仍属于待完成的 0.5.0 波次。

## 基线状态

权威的逐语言列表见 [adapter status](../languages/adapter-status.md)。
Go 通过 `adapters/otel` 和 `trace.Tracer` 映射事件。Python、TypeScript、Java、
Rust、R、C#、Ruby、PHP、Elixir、Lua、C、C++、Fortran、Haskell、OCaml、Swift、
Dart、Perl、D、Delphi/Free Pascal、Objective-C、Nim、V、Zig、Julia、
MATLAB/Octave、Erlang 和 COBOL 提供基于调用方 OTLP/HTTP transport 的
transport-seam sink。其他实现尚无 in-tree OTel sink。当前所有实现只使用确定性
fixture 或内存 exporter 测试；不宣称 live Collector、采样策略或厂商后端。

Go 以及 Python、TypeScript、Java、Rust、C#、C++、Swift、Dart、Elixir、Ruby、
OCaml、Perl、C、Erlang、Julia、Fortran、Haskell、R、PHP、Delphi/Free Pascal、
MATLAB/Octave、Objective-C、COBOL、PowerShell、Zig、V、D、Nim 的 OTel sink
已提供 metrics 投影。只映射 span 的 OTel sink 仍是 metrics emission 的诚实部分
覆盖。

## 测试

使用内存 exporter 或注入 transport。必需断言包括：span 名称、trace/span 标识
形状、起止时间、默认省略 session/run 关联属性、显式关联 opt-in、默认 data 排除、
显式 allowlist、2xx 成功和非 2xx 错误。Metrics 投影测试必须断言导出指标名称、
有界标签、在 transport 前拒绝额外标签或关联标签，以及非 2xx 错误。
