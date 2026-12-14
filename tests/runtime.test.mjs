import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { runTurn } from "../desktop/harness.mjs";

test("DSH tool execution, streaming and persisted session resume", async (t) => {
  const home = mkdtempSync(tmpdir() + "/assistant-");
  const requests = [];
  const server = createServer(async (req, res) => {
    let data = "";
    for await (const chunk of req) data += chunk;
    requests.push(JSON.parse(data));
    const tool = requests.length === 1;
    const delta = tool
      ? {
          tool_calls: [
            {
              index: 0,
              id: "call_1",
              type: "function",
              function: {
                name: "lookup",
                arguments: JSON.stringify({ input: "{}" }),
              },
            },
          ],
        }
      : { content: "已完成" };
    res.writeHead(200, { "content-type": "text/event-stream" });
    res.end(
      "data: " +
        JSON.stringify({
          choices: [{ delta, finish_reason: tool ? "tool_calls" : "stop" }],
        }) +
        "\n\ndata: [DONE]\n\n",
    );
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    server.close();
    rmSync(home, { recursive: true, force: true });
  });
  const calls = [];
  const params = {
    home,
    id: randomUUID(),
    config: {
      url: "http://127.0.0.1:" + server.address().port,
      model: "example",
      prompt: "hello",
    },
    input: "first",
    tools: { lookup: "Test lookup" },
    invoke: (action) => {
      calls.push(action);
      return "found";
    },
    signal: AbortSignal.timeout(30000),
  };
  assert.equal(await runTurn(params), "已完成");
  assert.deepEqual(calls, ["lookup", "delta"]);
  assert.ok(
    requests[1].messages.some(
      (x) => x.role === "tool" && x.content === "found",
    ),
  );
  await runTurn({ ...params, resume: true, input: "second" });
  assert.ok(requests.at(-1).messages.some((x) => x.content === "first"));
});
