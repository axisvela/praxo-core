import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  serverExternalPackages: ["@axisvela/praxo-core"],
  turbopack: { root: process.cwd() },
};

export default nextConfig;
