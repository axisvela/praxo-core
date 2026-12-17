import { PraxoError } from "../errors";

export const HTTP_RESPONSE_LIMIT = 16 << 20;
export const HTTP_ERROR_LIMIT = 64 << 10;
export const HTTP_STREAM_LIMIT = 64 << 20;

export async function readBoundedBody(
  response: Response,
  provider: string,
  limit: number
): Promise<string> {
  if (!response.body) {
    const text = await response.text();
    if (Buffer.byteLength(text, "utf8") > limit) {
      throw new PraxoError(`${provider}: response exceeds size limit`);
    }
    return text;
  }
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > limit) {
      await reader.cancel();
      throw new PraxoError(`${provider}: response exceeds size limit`);
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(bytes);
}

export function addStreamBytes(
  total: number,
  amount: number,
  provider: string
): number {
  if (amount > HTTP_STREAM_LIMIT - total) {
    throw new PraxoError(`${provider}: stream exceeds size limit`);
  }
  return total + amount;
}
