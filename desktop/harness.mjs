import { DeepSeekHarness } from "@deepseek-ai/dsh-sdk-client";
import { fileURLToPath } from "node:url";
import { createServer } from "node:http";
import { randomUUID } from "node:crypto";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

export async function runTurn({
  home,
  id,
  config,
  input,
  tools,
  invoke,
  signal,
  resume,
}) {
  const ticket = randomUUID();
  const server = createServer(async (req, res) => {
    if (req.headers.authorization !== ticket || req.method !== "POST") {
      res.writeHead(403).end();
      return;
    }
    try {
      let body = "";
      for await (const chunk of req.setEncoding("utf8")) body += chunk;
      const { action, data } = JSON.parse(body);
      signal.throwIfAborted();
      const result = await invoke(action, data);
      res.end(typeof result === "string" ? result : JSON.stringify(result));
    } catch (error) {
      res.writeHead(400).end(error.message);
    }
  });
  await new Promise((resolve, reject) =>
    server.once("error", reject).listen(0, "127.0.0.1", resolve),
  );
  const sessions = join(home, "history", id);
  const skills = join(home, "skills");
  for (const path of [sessions, skills]) mkdirSync(path, { recursive: true });
  const options = {
    ...config,
    tools,
    ticket,
    skills,
    bridge: "http://127.0.0.1:" + server.address().port,
  };
  const harness = new DeepSeekHarness({
    dshBin: fileURLToPath(new URL("../runtime/boot.mjs", import.meta.url)),
    cwd: home,
    dshHome: home,
    provider: "assistant-api",
    model: config.model,
    env: {
      ...process.env,
      ELECTRON_RUN_AS_NODE: "1",
      DSH_HOME: home,
      DSH_SESSION_ROOT: sessions,
      ASSISTANT_CONFIG: JSON.stringify(options),
    },
  });
  const stop = () => void harness.close().catch(() => {});
  signal.addEventListener("abort", stop);
  try {
    signal.throwIfAborted();
    await harness.start();
    const session = resume
      ? await harness.resumeSession(id)
      : harness.session(id);
    const result = await session.run(input);
    const failure = result.events.findLast((e) => e.type === "turn/end")?.data
      .reason?.error;
    if (
      failure ||
      !result.finalResponse ||
      result.finishReason === "max-tokens"
    )
      throw Error(
        failure?.message || "模型没有完整返回内容 " + result.finishReason,
      );
    return result.finalResponse;
  } finally {
    signal.removeEventListener("abort", stop);
    server.closeAllConnections();
    server.close();
    await harness.close();
  }
}
