import type { AgentOptions } from "../agent";

export function copyOptions(options: AgentOptions): AgentOptions {
  return {
    ...options,
    memoryFiles: options.memoryFiles && [...options.memoryFiles],
    middleware: options.middleware && [...options.middleware],
    modelMiddleware: options.modelMiddleware && [...options.modelMiddleware],
    allowedTools: options.allowedTools && [...options.allowedTools],
    interruptOn: options.interruptOn && [...options.interruptOn],
    scope: options.scope && {
      ...options.scope,
      names: options.scope.names && [...options.scope.names],
    },
    context: options.context && Object.assign(
      Object.create(Object.getPrototypeOf(options.context)),
      options.context
    ),
    responseFormat: options.responseFormat && {
      ...options.responseFormat,
      schema: options.responseFormat.schema &&
        structuredClone(options.responseFormat.schema),
    },
  };
}
