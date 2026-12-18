import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { mkdtemp, realpath, readFile, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { addresses, startRemote } from "../desktop/remote.mjs";

const host = addresses()[0];
assert.ok(host, "Requires a private network interface");
const root = await realpath(
  await mkdtemp(join(tmpdir(), "assistant-remote-build-")),
);
let remote, fixture;
try {
  await writeFile(
    join(root, "package.json"),
    JSON.stringify({ scripts: { build: "node fixture.cjs" } }),
  );
  await writeFile(
    join(root, "fixture.cjs"),
    [
      'const fs=require("node:fs");',
      'if(!fs.existsSync("retried")){fs.writeFileSync("retried","1");console.error("fixture failed");process.exit(1);}',
      'fs.mkdirSync("dist");',
      'fs.writeFileSync("dist/index.html","verified artifact");',
    ].join("\n"),
  );
  const events = [];
  let approvals = 0,
    link;
  remote = await startRemote({
    root,
    home: root,
    host,
    profile: {},
    changed: () => {},
    encode: async (url) => {
      link = url;
      return "";
    },
    approve: async (address) => address === host,
    approveTable: async (url, index) =>
      url === "https://example.org/report" && index === 1,
    fetchTable: async () =>
      "<table><tr><th>类别</th><th>总计</th></tr><tr><td>交通</td><td>75</td></tr></table>",
    approveBuild: async (detail) => {
      approvals++;
      return (
        detail.startsWith(root + "\n") && detail.includes("node fixture.cjs")
      );
    },
    onComplete: (_, status) => events.push(status),
    run: async () => {
      throw Error("unexpected command");
    },
  });
  const simulator = process.argv[2];
  if (simulator) {
    fixture = createServer((req, res) => {
      if (req.url !== "/pair" || req.method !== "GET")
        return res.writeHead(404).end();
      res.writeHead(200, { "Cache-Control": "no-store" }).end(link);
      fixture.close();
    });
    await new Promise((resolve, reject) =>
      fixture.once("error", reject).listen(0, "127.0.0.1", resolve),
    );
  }
  const proc = spawn(
    simulator ? "flutter" : "dart",
    simulator
      ? [
          "test",
          "--no-pub",
          "-d",
          simulator,
          "--dart-define=BUILD_FIXTURE_PORT=" + fixture.address().port,
          "integration_test/remote_build_test.dart",
          "-r",
          "expanded",
        ]
      : ["run", "tool/check_remote_build.dart"],
    {
      cwd: fileURLToPath(new URL("../mobile/", import.meta.url)),
      stdio: ["pipe", "inherit", "inherit"],
      timeout: simulator ? 220000 : 70000,
    },
  );
  proc.stdin.end(simulator ? "" : link + "\n");
  const code = await new Promise((resolve, reject) => {
    proc.once("error", reject);
    proc.once("exit", resolve);
  });
  assert.equal(code, 0);
  assert.equal(approvals, 2);
  const expected = ["构建失败", "构建通过"];
  if (simulator) {
    expected.push("已完成");
    const report = remote.snapshot().recent[0];
    assert.equal(report.type, "table");
    assert.equal(
      await readFile(join(root, report.changes[0]), "utf8"),
      '\uFEFF"类别","总计"\r\n"交通","75"\r\n',
    );
    console.log("Verified phone-reviewed CSV and desktop file contents");
  }
  assert.deepEqual(events, expected);
  console.log(
    "Pinned HTTPS and mobile build feed passed, 2 build approvals, " +
      events.length +
      " completion callbacks, artifact SHA-256 verified",
  );
} finally {
  fixture?.close();
  remote?.close();
  await rm(root, { recursive: true, force: true });
}
