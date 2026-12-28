import type { Client } from "./kelivela";

interface SdkModule {
  Client: new (endpoint: string, token: string, timeoutMs?: number) => Client;
}

let cachedSdk: SdkModule | undefined;

function tryLoadSdk(): SdkModule | undefined {
  if (cachedSdk) return cachedSdk;
  try {
    cachedSdk = require("@axisvela/kelivela-open") as SdkModule;
    return cachedSdk;
  } catch (error) {
    const code = (error as NodeJS.ErrnoException | undefined)?.code;
    const message = error instanceof Error ? error.message : String(error);
    if (code === "MODULE_NOT_FOUND" &&
        message.split("\n", 1)[0] === "Cannot find module '@axisvela/kelivela-open'") {
      return undefined;
    }
    throw error;
  }
}

export function createSdkClient(endpoint: string, token: string, timeoutMs?: number): Client {
  const sdk = tryLoadSdk();
  if (!sdk) {
    throw new Error(
      "@axisvela/kelivela-open is required for the default KELIVELA client; install it or inject a client/clientFactory"
    );
  }
  return new sdk.Client(endpoint, token, timeoutMs);
}
