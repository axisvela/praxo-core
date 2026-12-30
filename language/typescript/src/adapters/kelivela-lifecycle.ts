import { APIError } from "./kelivela-error";
import type { Client, Sandbox } from "./kelivela";

export async function closeSandbox(
  client: Client, id: string, key: string, pollMs: number
): Promise<Sandbox> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let expired = false;
  const unknown = () => new APIError(
    0, "UNAVAILABLE", `sandbox ${id} cleanup outcome is unknown: timed out`
  );
  try {
    return await Promise.race([
      (async () => {
        await client.closeSandbox(id, key);
        if (expired) throw unknown();
        const sandbox = await client.waitSandboxClosed(id, 30_000, pollMs);
        if (sandbox.id !== id || sandbox.state !== "closed") {
          throw new APIError(0, "UNAVAILABLE", `sandbox ${id} cleanup outcome is unknown`);
        }
        return sandbox;
      })(),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          expired = true;
          reject(unknown());
        }, 30_000);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}
