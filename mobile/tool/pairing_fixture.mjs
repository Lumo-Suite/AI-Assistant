import { startRemote } from "../../desktop/remote.mjs";
import { createServer } from "node:http";
import { mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
const home = await mkdtemp(join(tmpdir(), "assistant-pairing-"));
let turn = 0;
const model = createServer(async (req, res) => {
  let raw = "";
  for await (const part of req) raw += part;
  const { messages, tools } = JSON.parse(raw);
  const history = JSON.stringify(messages);
  const valid =
    !tools?.length &&
    history.includes("旅行") &&
    (++turn === 1 ||
      (turn === 2 && history.includes("回复旅行") && history.includes("继续")));
  const content = valid
    ? turn === 1
      ? "回复旅行"
      : "回复继续"
    : "invalid history or tools";
  res.writeHead(200, { "content-type": "text/event-stream" });
  res.end(
    "data: " +
      JSON.stringify({
        choices: [{ delta: { content }, finish_reason: "stop" }],
      }) +
      "\n\ndata: [DONE]\n\n",
  );
});
await new Promise((r) => model.listen(0, "127.0.0.1", r));
let pair;
const server = await startRemote({
  host: "127.0.0.1",
  root: null,
  home,
  profile: { model: "demo", url: "http://127.0.0.1:" + model.address().port },
  approve: async () => true,
  approveTest: async () => true,
  changed: () => {},
  encode: async (value) => {
    pair = value;
    return "";
  },
});
process.stdout.write(pair + "\n");
for await (const _ of process.stdin) break;
server.close();
model.close();
await rm(home, { recursive: true, force: true });
