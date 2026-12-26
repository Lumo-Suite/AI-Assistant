import { resolve } from "node:path";

// Windows paths are case-insensitive and may use either slash separator.
export function samePath(left, right) {
  const normalize = (value) => {
    const path = resolve(String(value)).replace(/[\\/]+$/, "");
    return process.platform === "win32" ? path.toLowerCase() : path;
  };
  return normalize(left) === normalize(right);
}
