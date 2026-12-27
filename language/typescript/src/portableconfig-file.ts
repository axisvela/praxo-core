import * as fs from "node:fs";

export function readBounded(path: string, limit: number): Uint8Array {
  const descriptor = fs.openSync(path, "r");
  try {
    const input = Buffer.alloc(limit + 1);
    let length = 0;
    while (length < input.length) {
      const count = fs.readSync(descriptor, input, length, input.length - length, null);
      if (count === 0) break;
      length += count;
    }
    return input.subarray(0, length);
  } finally {
    fs.closeSync(descriptor);
  }
}
