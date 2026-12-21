import { PolicyError } from "../errors";
import { Event, Sink } from "../event";
import {
  Middleware,
  MiddlewareToolCall,
  ModelCall,
  ToolResult,
} from "./base";

const PII_REDACTION_MAX_DEPTH = 32;
const PII_REDACTION_MAX_NODES = 4096;
const PII_REDACTION_MAX_STRING_BYTES = 1 << 20;

export type PIIFieldPolicy = "keep" | "drop" | "reject";

export interface PIIBlockPolicy {
  imageUrl?: PIIFieldPolicy;
  data?: PIIFieldPolicy;
}

export interface PIIRule {
  name: string;
  pattern: RegExp;
  replacement: string;
}

export function newPiiRule(
  name: string,
  pattern: string,
  replacement: string
): PIIRule {
  return { name, pattern: new RegExp(pattern, "g"), replacement };
}

export function defaultPiiRules(): PIIRule[] {
  return [
    newPiiRule(
      "email",
      "[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}",
      "[REDACTED:email]"
    ),
    newPiiRule("ssn", "\\b\\d{3}-\\d{2}-\\d{4}\\b", "[REDACTED:ssn]"),
    newPiiRule(
      "credit_card",
      "\\b(?:\\d{4}[ -]?){3}\\d{4}\\b",
      "[REDACTED:credit_card]"
    ),
    newPiiRule(
      "phone",
      "\\b(?:\\+?1[-. ]?)?\\(?\\d{3}\\)?[-. ]?\\d{3}[-. ]?\\d{4}\\b",
      "[REDACTED:phone]"
    ),
  ];
}

export class PIIRedactor {
  constructor(readonly rules: PIIRule[] = []) {}

  redact(text: string): string {
    let out = text;
    for (const rule of this.rules) {
      out = out.replace(
        rule.pattern,
        rule.replacement || "[REDACTED]"
      );
    }
    return out;
  }
}

export function redactValue(
  redactor: PIIRedactor,
  value: unknown
): unknown {
  if (typeof value === "string") return redactor.redact(value);
  if (Buffer.isBuffer(value)) {
    return redactor.redact(value.toString("utf8"));
  }
  if (Array.isArray(value)) {
    return value.map((item) => redactValue(redactor, item));
  }
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [key, item] of Object.entries(
      value as Record<string, unknown>
    )) {
      Object.defineProperty(out, key, {
        value: redactValue(redactor, item),
        enumerable: true,
        writable: true,
        configurable: true,
      });
    }
    return out;
  }
  return value;
}

function applyBlockField(
  value: string | undefined,
  field: string,
  policy: PIIFieldPolicy | undefined
): string | undefined {
  const mode = policy ?? "keep";
  if (mode !== "keep" && mode !== "drop" && mode !== "reject") {
    throw new PolicyError(`pii: invalid ${field} block policy ${String(policy)}`);
  }
  if (value === undefined || value === "") return value;
  if (mode === "keep") return value;
  if (mode === "drop") return undefined;
  throw new PolicyError(`pii: ${field} content block rejected`);
}

export function piiMiddleware(
  redactor: PIIRedactor,
  blockPolicy: PIIBlockPolicy = {}
): Middleware {
  applyBlockField(undefined, "image_url", blockPolicy.imageUrl);
  applyBlockField(undefined, "data", blockPolicy.data);
  return {
    name: "pii",
    beforeModel(call: ModelCall): void {
      const messages = structuredClone(call.request.messages);
      for (const message of messages) {
        message.content = redactor.redact(message.content ?? "");
        for (const block of message.contentBlocks ?? []) {
          block.text = redactor.redact(block.text ?? "");
          block.imageUrl = applyBlockField(
            block.imageUrl,
            "image_url",
            blockPolicy.imageUrl
          );
          block.data = applyBlockField(
            block.data,
            "data",
            blockPolicy.data
          );
        }
        for (const toolCall of message.toolCalls ?? []) {
          toolCall.arguments = redactValue(
            redactor,
            toolCall.arguments
          ) as Record<string, unknown>;
        }
      }
      call.request.messages = messages;
    },
    afterTool(_call: MiddlewareToolCall, result: ToolResult): void {
      result.value = redactValue(redactor, result.value);
    },
  };
}

function redactEventValue(
  redactor: PIIRedactor,
  value: unknown,
  depth: number,
  state: { nodes: number }
): unknown {
  if (depth > PII_REDACTION_MAX_DEPTH) {
    throw new PolicyError("pii: event data exceeds redaction max depth");
  }
  if (depth > 0) {
    state.nodes += 1;
    if (state.nodes > PII_REDACTION_MAX_NODES) {
      throw new PolicyError("pii: event data exceeds redaction max nodes");
    }
  }
  if (typeof value === "string") {
    if (Buffer.byteLength(value, "utf8") > PII_REDACTION_MAX_STRING_BYTES) {
      throw new PolicyError("pii: event data exceeds redaction max string size");
    }
    return redactor.redact(value);
  }
  if (Buffer.isBuffer(value)) {
    if (value.length > PII_REDACTION_MAX_STRING_BYTES) {
      throw new PolicyError("pii: event data exceeds redaction max string size");
    }
    return redactor.redact(value.toString("utf8"));
  }
  if (Array.isArray(value)) {
    return value.map((item) =>
      redactEventValue(redactor, item, depth + 1, state)
    );
  }
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [key, item] of Object.entries(
      value as Record<string, unknown>
    )) {
      Object.defineProperty(out, key, {
        value: redactEventValue(redactor, item, depth + 1, state),
        enumerable: true,
        writable: true,
        configurable: true,
      });
    }
    return out;
  }
  return value;
}

export class PIIRedactedSink implements Sink {
  constructor(
    private readonly sink: Sink,
    private readonly redactor: PIIRedactor
  ) {}

  async emit(event: Event): Promise<void> {
    if (!this.sink) return;
    const copy: Event = { ...event };
    if (event.data !== undefined) {
      copy.data = redactEventValue(this.redactor, event.data, 0, {
        nodes: 1,
      }) as Record<string, unknown>;
    }
    await this.sink.emit(copy);
  }
}
