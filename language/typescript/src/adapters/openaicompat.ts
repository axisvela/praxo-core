import { AbortError, PraxoError } from "../errors";
import {
  HTTP_ERROR_LIMIT,
  HTTP_RESPONSE_LIMIT,
  addStreamBytes,
  readBoundedBody,
} from "./httpBudget";
import {
  Message,
  Request,
  Response as ModelResponse,
  ROLE_ASSISTANT,
  StreamingModel,
  ToolCall,
  Usage,
  usage,
} from "../model";

export const PROVIDER_BASE_URLS: Record<string, string> = {
  openai: "https://api.openai.com/v1",
  deepseek: "https://api.deepseek.com/v1",
  kimi: "https://api.moonshot.cn/v1",
  moonshot: "https://api.moonshot.cn/v1",
  openrouter: "https://openrouter.ai/api/v1",
  groq: "https://api.groq.com/openai/v1",
  together: "https://api.together.xyz/v1",
};

export interface OpenAIConfig {
  baseUrl: string;
  apiKey?: string;
  model?: string;
  timeoutMs?: number;
  headers?: Record<string, string>;
}

const MAX_STREAM_BUFFER = 8 << 20;
const MAX_STREAM_TEXT = 32 << 20;
const MAX_STREAM_TOOL = 8 << 20;
const MAX_STREAM_CALLS = 1024;

export function openAICompatibleConfig(
  provider: string,
  model: string,
  apiKey = "",
  options: Omit<OpenAIConfig, "baseUrl" | "model" | "apiKey"> = {}
): OpenAIConfig {
  const baseUrl = PROVIDER_BASE_URLS[provider.trim().toLowerCase()];
  if (!baseUrl) {
    throw new Error(`unknown OpenAI-compatible provider: ${provider}`);
  }
  return { baseUrl, apiKey, model, ...options };
}

export class OpenAICompatibleModel implements StreamingModel {
  constructor(private readonly config: OpenAIConfig) {}

  async generate(request: Request): Promise<ModelResponse> {
    return this.withSignal(request.signal, async (signal) => {
      const response = await this.post(request, false, signal);
      const body = await readBoundedBody(
        response,
        "openaicompat",
        HTTP_RESPONSE_LIMIT
      );
      const data = JSON.parse(body) as Record<string, unknown>;
      return this.parseResponse(data);
    });
  }

  async generateStream(
    request: Request,
    onDelta: (delta: string) => void
  ): Promise<ModelResponse> {
    return this.withSignal(request.signal, async (signal) => {
      const response = await this.post(request, true, signal);
      if (!response.body) {
        throw new PraxoError("openaicompat: response has no stream body");
      }
      return this.readStream(response.body, onDelta);
    });
  }

  private async post(
    request: Request,
    stream: boolean,
    signal: AbortSignal
  ): Promise<Awaited<ReturnType<typeof fetch>>> {
    const response = await this.send(request, stream, signal, stream);
    if (response.ok) return response;
    const body = await readBoundedBody(
      response,
      "openaicompat",
      HTTP_ERROR_LIMIT
    );
    if (stream && (response.status === 400 || response.status === 422)) {
      const retry = await this.send(request, stream, signal, false);
      if (retry.ok) return retry;
      const retryBody = await readBoundedBody(
        retry,
        "openaicompat",
        HTTP_ERROR_LIMIT
      );
      throw new PraxoError(
        `openaicompat: HTTP ${retry.status}: ${retryBody.slice(0, 512)}`
      );
    }
    throw new PraxoError(
      `openaicompat: HTTP ${response.status}: ${body.slice(0, 512)}`
    );
  }

  private async send(
    request: Request,
    stream: boolean,
    signal: AbortSignal,
    includeUsage: boolean
  ): Promise<Awaited<ReturnType<typeof fetch>>> {
    return fetch(this.endpoint(), {
      method: "POST",
      headers: this.headers(),
      body: JSON.stringify(this.payload(request, stream, includeUsage)),
      signal,
      redirect: "manual",
    });
  }

  private async readStream(
    body: ReadableStream<Uint8Array>,
    onDelta: (delta: string) => void
  ): Promise<ModelResponse> {
    const reader = body.getReader();
    const decoder = new TextDecoder();
    let buffer = "";
    const content: string[] = [];
    const calls = new Map<
      number,
      { id: string; name: string; arguments: string }
    >();
    let finishReason: string | undefined;
    let total: Usage | undefined;
    let finished = false;
    let contentLength = 0;
    let toolBytes = 0;
    let receivedBytes = 0;
    let failed = false;

    const consumeLine = (raw: string): boolean => {
      const line = raw.trim();
      if (!line.startsWith("data:")) return false;
      const chunk = line.slice(5).trim();
      if (!chunk) return false;
      if (chunk === "[DONE]") return true;
      const event = JSON.parse(chunk) as Record<string, unknown>;
      if (Object.prototype.hasOwnProperty.call(event, "usage")) {
        const parsed = parseUsage(event.usage);
        if (parsed) total = parsed;
      }
      for (const choice of (event.choices as Record<string, unknown>[]) ?? []) {
        finishReason =
          (choice.finish_reason as string | undefined) ?? finishReason;
        const delta = (choice.delta as Record<string, unknown>) ?? {};
        const text = delta.content;
        if (typeof text === "string" && text) {
          contentLength += text.length;
          if (contentLength > MAX_STREAM_TEXT) {
            throw new PraxoError("openaicompat: stream text exceeds limit");
          }
          content.push(text);
          onDelta(text);
        }
        for (const item of (delta.tool_calls as Record<string, unknown>[]) ?? []) {
          const callIndex = Number(item.index ?? 0);
          if (!calls.has(callIndex) && calls.size >= MAX_STREAM_CALLS) {
            throw new PraxoError("openaicompat: stream exceeds tool call limit");
          }
          const slot = calls.get(callIndex) ?? {
            id: "",
            name: "",
            arguments: "",
          };
          if (item.id) {
            slot.id = String(item.id);
            toolBytes += slot.id.length;
          }
          const fn = (item.function as Record<string, unknown>) ?? {};
          if (fn.name) {
            const value = String(fn.name);
            slot.name += value;
            toolBytes += value.length;
          }
          if (fn.arguments) {
            const value = String(fn.arguments);
            slot.arguments += value;
            toolBytes += value.length;
          }
          if (toolBytes > MAX_STREAM_TOOL) {
            throw new PraxoError("openaicompat: stream tool metadata exceeds limit");
          }
          calls.set(callIndex, slot);
        }
      }
      return false;
    };

    try {
      while (!finished) {
        const { done, value } = await reader.read();
        if (!done) {
          receivedBytes = addStreamBytes(
            receivedBytes,
            value.byteLength,
            "openaicompat"
          );
        }
        if (done) {
          buffer += decoder.decode();
          if (buffer.length > MAX_STREAM_BUFFER) {
            throw new PraxoError("openaicompat: stream line exceeds limit");
          }
          if (buffer.trim()) finished = consumeLine(buffer);
          break;
        }
        buffer += decoder.decode(value, { stream: true });
        if (buffer.length > MAX_STREAM_BUFFER) {
          throw new PraxoError("openaicompat: stream line exceeds limit");
        }
        let index = buffer.indexOf("\n");
        while (index >= 0) {
          const line = buffer.slice(0, index);
          buffer = buffer.slice(index + 1);
          index = buffer.indexOf("\n");
          if (consumeLine(line)) {
            finished = true;
            buffer = "";
            break;
          }
        }
      }
      if (!finished && !finishReason) {
        throw new PraxoError("openaicompat: stream ended before completion");
      }
      const toolCalls: ToolCall[] = [...calls.entries()]
        .sort((a, b) => a[0] - b[0])
        .map(([index, slot]) => buildCall(index, slot));
      return {
        message: {
          role: ROLE_ASSISTANT,
          content: content.join(""),
          toolCalls,
        },
        ...(total ? { usage: total } : {}),
        finishReason,
      };
    } catch (error) {
      failed = true;
      throw error;
    } finally {
      try {
        await reader.cancel();
      } catch (error) {
        if (!failed) throw error;
      } finally {
        try {
          reader.releaseLock();
        } catch (error) {
          if (!failed) throw error;
        }
      }
    }
  }

  private parseResponse(data: Record<string, unknown>): ModelResponse {
    const choices = (data.choices as Record<string, unknown>[]) ?? [];
    if (!choices.length) {
      throw new PraxoError("openaicompat: response has no choices");
    }
    const choice = choices[0];
    const message = (choice.message as Record<string, unknown>) ?? {};
    const rawCalls = (message.tool_calls as Record<string, unknown>[]) ?? [];
    const parsedUsage = parseUsage(data.usage);
    return {
      message: {
        role: ROLE_ASSISTANT,
        content: String(message.content ?? ""),
        toolCalls: rawCalls.map((call, index) => buildCall(index, call)),
      },
      ...(parsedUsage ? { usage: parsedUsage } : {}),
      finishReason: choice.finish_reason as string | undefined,
    };
  }

  private payload(
    request: Request,
    stream: boolean,
    includeUsage: boolean
  ): Record<string, unknown> {
    const messages = request.messages.map((message: Message) =>
      openAIMessage(message)
    );
    const payload: Record<string, unknown> = {
      model: request.model ?? this.config.model ?? "",
      messages,
      stream,
    };
    if (stream && includeUsage) {
      payload.stream_options = { include_usage: true };
    }
    if (request.tools?.length) {
      payload.tools = request.tools.map((spec) => {
        const fn: Record<string, unknown> = {
          name: spec.name,
          description: spec.description,
        };
        if (spec.parameters !== undefined) fn.parameters = spec.parameters;
        return { type: "function", function: fn };
      });
    }
    if (request.toolChoice !== undefined) {
      payload.tool_choice = request.toolChoice;
    }
    if (request.responseFormat) {
      payload.response_format = {
        type: "json_schema",
        json_schema: {
          name: request.responseFormat.name ?? "output",
          schema: request.responseFormat.schema ?? {},
        },
      };
    }
    if (request.temperature) {
      payload.temperature = request.temperature;
    }
    return payload;
  }

  private endpoint(): string {
    return this.config.baseUrl.replace(/\/+$/, "") + "/chat/completions";
  }

  private headers(): Record<string, string> {
    const headers: Record<string, string> = {
      "Content-Type": "application/json",
      Accept: "application/json",
    };
    if (this.config.apiKey) {
      headers.Authorization = `Bearer ${this.config.apiKey}`;
    }
    return { ...headers, ...(this.config.headers ?? {}) };
  }

  private async withSignal<T>(
    signal: AbortSignal | undefined,
    fn: (signal: AbortSignal) => Promise<T>
  ): Promise<T> {
    const controller = new AbortController();
    const timer = this.config.timeoutMs
      ? setTimeout(() => controller.abort(), this.config.timeoutMs)
      : undefined;
    const onAbort = (): void => controller.abort();
    signal?.addEventListener("abort", onAbort);
    try {
      if (signal?.aborted) throw new AbortError();
      return await fn(controller.signal);
    } catch (error) {
      if (controller.signal.aborted) throw new AbortError();
      throw error;
    } finally {
      if (timer) clearTimeout(timer);
      signal?.removeEventListener("abort", onAbort);
    }
  }
}

function buildCall(
  index: number,
  raw: Record<string, unknown>
): ToolCall {
  const fn =
    (raw.function as Record<string, unknown> | undefined) ?? {
      name: raw.name,
      arguments: raw.arguments,
    };
  const argumentsText = String(fn.arguments ?? "{}");
  let args: Record<string, unknown>;
  try {
    const parsed = JSON.parse(argumentsText);
    args =
      parsed && typeof parsed === "object" && !Array.isArray(parsed)
        ? (parsed as Record<string, unknown>)
        : { content: parsed };
  } catch {
    args = { content: argumentsText };
  }
  return {
    id: String(raw.id ?? `call-${index}`),
    name: String(fn.name ?? ""),
    arguments: args,
  };
}

function openAIMessage(message: Message): Record<string, unknown> {
  const out: Record<string, unknown> = { role: message.role };
  const content = openAIContent(message);
  if (content !== undefined) out.content = content;
  if (message.toolCalls?.length) {
    out.tool_calls = message.toolCalls.map((call) => ({
      id: call.id,
      type: "function",
      function: {
        name: call.name,
        arguments: JSON.stringify(call.arguments),
      },
    }));
  }
  if (message.toolId !== undefined) out.tool_call_id = message.toolId;
  return out;
}

function openAIContent(message: Message): unknown {
  const blocks = message.contentBlocks ?? [];
  if (blocks.length === 0) {
    return message.content ? message.content : undefined;
  }
  const parts: Record<string, unknown>[] = [];
  if (message.content) parts.push({ type: "text", text: message.content });
  for (const block of blocks) {
    if (block.type === "text") {
      if (!block.text) {
        throw new PraxoError("openaicompat: text content block is empty");
      }
      parts.push({ type: "text", text: block.text });
    } else if (block.type === "image_url") {
      if (!block.imageUrl) {
        throw new PraxoError("openaicompat: image_url content block is empty");
      }
      parts.push({ type: "image_url", image_url: { url: block.imageUrl } });
    } else {
      throw new PraxoError(
        `openaicompat: unsupported content block type "${block.type}"`
      );
    }
  }
  if (parts.length === 0) return undefined;
  if (parts.length === 1 && parts[0].type === "text") {
    return parts[0].text;
  }
  return parts;
}

function parseUsage(raw: unknown): Usage | undefined {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return undefined;
  const value = raw as Record<string, unknown>;
  const prompt = tokenCount(value.prompt_tokens);
  const completion = tokenCount(value.completion_tokens);
  if (prompt === undefined && completion === undefined) return undefined;
  const details =
    value.prompt_tokens_details &&
    typeof value.prompt_tokens_details === "object" &&
    !Array.isArray(value.prompt_tokens_details)
      ? (value.prompt_tokens_details as Record<string, unknown>)
      : {};
  const cached = tokenCount(details.cached_tokens);
  return usage(prompt ?? 0, completion ?? 0, cached ?? 0);
}

function tokenCount(raw: unknown): number | undefined {
  if (raw === undefined || raw === null) return undefined;
  const value = Number(raw);
  if (!Number.isFinite(value) || value < 0) return undefined;
  return value;
}
