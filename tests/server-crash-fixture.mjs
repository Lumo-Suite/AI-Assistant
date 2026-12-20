import { randomUUID } from "node:crypto";
import { pairable } from "./remote-fixture.mjs";
import { serverRecovery } from "../desktop/server-recovery.mjs";

process.once("message", async ({ root, dir, key }) => {
  const journal = serverRecovery(root, key, dir);
  const a = await pairable(
    { after() {} },
    { root, journal: () => journal },
    [],
  );
  await a.pair();
  for (const text of ["pending approval", "queued only"]) {
    const [status] = await a.post("start", {
      id: randomUUID(),
      text,
      enqueue: true,
    });
    if (status !== 200) throw Error("Queue not ready");
  }
  process.send({ review: a.remote.snapshot().review.id });
});
