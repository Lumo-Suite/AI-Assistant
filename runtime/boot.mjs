import { boot, installFailLoud } from "@deepseek-ai/dsh-app-boot";
import { fileURLToPath } from "node:url";
installFailLoud("assistant");
const ctx = await boot(
  "assistant",
  fileURLToPath(new URL("./cordis.yml", import.meta.url)),
  undefined,
  (ctx) => {
    ctx.logger.exporter({
      levels: { default: 2 },
      export: ({ type, args }) => {
        if (type === "error" || type === "warn") console.error(...args);
      },
    });
  },
  import.meta.url,
);
process.stdin.once("end", async () => {
  await ctx.fiber.dispose();
  process.exit();
});
