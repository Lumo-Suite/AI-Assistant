import { mkdir, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const root = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const output = join(root, "dist", "assistant-native");
await mkdir(join(root, "dist"), { recursive: true });

if (process.platform === "darwin") {
  const result = spawnSync(
    "swiftc",
    ["-O", join(root, "native", "Assistant.swift"), "-o", output],
    {
      stdio: "inherit",
    },
  );
  if (result.status !== 0) process.exit(result.status || 1);
} else {
  // The Electron platform adapter provides Windows and Linux implementations.
  // Keep a small manifest so packaged builds can be inspected without a
  // macOS-only Swift binary.
  await writeFile(
    output + ".platform.json",
    JSON.stringify(
      { platform: process.platform, nativeHelper: false },
      null,
      2,
    ) + "\n",
  );
}
