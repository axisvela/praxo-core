# OpenAI 兼容模型适配器

这是各 Core 实现原生模型适配器的基线映射。它是适配器指导，不是新的共享 Wire
契约，也不代表 provider 质量。基线不要求 streaming；支持 streaming 的实现必须单独
声明其范围。

## Provider 预设

以下 provider 提供 OpenAI-compatible chat-completions 端点，使用同一适配器和对应 base URL：

| Provider | Base URL |
| --- | --- |
| OpenAI | `https://api.openai.com/v1` |
| DeepSeek | `https://api.deepseek.com/v1` |
| Kimi / Moonshot | `https://api.moonshot.cn/v1` |
| OpenRouter | `https://openrouter.ai/api/v1` |
| Groq | `https://api.groq.com/openai/v1` |
| Together | `https://api.together.xyz/v1` |

Python 与 TypeScript 适配器提供这些预设；Anthropic 与 Gemini 使用原生适配器。

## 端点

`POST {baseURL}/chat/completions`，`content-type: application/json`，可选
`authorization: Bearer {apiKey}`。

## 请求映射

Core model request 映射为：

```json
{
  "model": "provider-model-id",
  "messages": [
    {"role": "system", "content": "..."},
    {"role": "user", "content": "..."},
    {
      "role": "assistant",
      "content": "",
      "tool_calls": [
        {
          "id": "call-1",
          "type": "function",
          "function": {"name": "echo", "arguments": "{\"text\":\"hi\"}"}
        }
      ]
    },
    {"role": "tool", "content": "{\"ok\":true}", "tool_call_id": "call-1"}
  ],
  "tools": [
    {
      "type": "function",
      "function": {
        "name": "echo",
        "description": "Echo arguments",
        "parameters": {"type": "object"}
      }
    }
  ],
  "tool_choice": "auto",
  "response_format": {"type": "json_object"},
  "temperature": 0
}
```

- 省略空的可选字段。
- `content` 为空时，纯文本 content block 列表合并为文本。
- 工具参数在 provider wire 上是 JSON 字符串。
- 只有 tool 消息包含 `tool_call_id`。

## 响应映射

适配器读取首个 choice：

- `message.content` 映射为 assistant content。
- `message.tool_calls[].function.arguments` 从 JSON 字符串解析为 Core 参数对象；
  非法 JSON 是错误，不是空参数。
- `message.tool_calls[].id` 与 `.function.name` 直接映射。
- `usage.prompt_tokens` / `usage.completion_tokens` 映射为 Core input/output token。
- `finish_reason` 映射为 Core response finish reason。

## 失败

- 非 2xx 返回 provider HTTP 错误，包含状态码和有界响应体。
- 缺少 base URL 时在网络调用前拒绝。
- 映射使用注入 transport 的确定性测试，默认 HTTP 传输使用 loopback server 测试。
  部分实现要求调用方提供 transport；映射测试不证明默认网络客户端已验证。

## 基线与状态

所有已声明 Core 的 OpenAI-compatible 适配器都有流式覆盖，限制按实现分别记录。
COBOL 已有基于调用方 transport program 的树内映射，包含 assistant tool-call 历史
及可选 delta program。C、C++、Fortran、Haskell、OCaml 和 D 也提供 transport seam。
PowerShell 继承 C# Core。协议映射、网络增量交付和真实 provider 验证是不同声明；
传输与平台范围见[适配器状态](../languages/adapter-status.md)。
