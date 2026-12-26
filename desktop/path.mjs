import { resolve } from "node:path";

// Windows paths are case-insensitive and may use either slash separator.
export function samePath(left, right) {
  const normalize = (value) => {
    let path = resolve(String(value)).replace(/[\\/]+$/, "");
    if (process.platform === "win32" && path.startsWith("\\\\?\\"))
      path = path.slice(4);
    return process.platform === "win32" ? path.toLowerCase() : path;
  };
  return normalize(left) === normalize(right);
}
