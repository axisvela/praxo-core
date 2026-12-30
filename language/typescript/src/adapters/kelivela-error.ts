export class APIError extends Error {
  readonly status: number;
  readonly code: string;
  readonly requestId: string;
  readonly operationId: string;

  constructor(
    status: number,
    code: string,
    message: string,
    options: { requestId?: string; operationId?: string } = {}
  ) {
    super(`kelivela: ${code}: ${message}`);
    this.name = "APIError";
    this.status = status;
    this.code = code;
    this.requestId = options.requestId ?? "";
    this.operationId = options.operationId ?? "";
  }
}
