import { resolve } from "node:path";

// Windows paths are case-insensitive and may use either slash separator.
export function samePath(left, right) {
  const normalize = (value) => {
    let raw = String(value);
    if (process.platform === "win32" && raw.startsWith("\\\\?\\"))
      raw = raw.slice(4);
    const path = resolve(raw).replace(/[\\/]+$/, "");
    return process.platform === "win32" ? path.toLowerCase() : path;
  };
  return normalize(left) === normalize(right);
}
