import { tr, locale } from "./i18n";
import { useEffect, useState } from "react";
import { call, api } from "./api";
import { GitHub } from "./GitHub";
import {
  FolderOpen,
  FolderPlus,
  Unplug,
  Check,
  X,
  RefreshCw,
  Square,
  Play,
  Trash2,
  Undo2,
} from "lucide-react";
type Artifact = { path: string; bytes: number; sha256: string };
const describeArtifact = (a: Artifact) =>
  a.path + " · " + a.bytes + " B\nSHA-256 · " + a.sha256;
type Snapshot = {
  addresses: string[];
  connection?: {
    github: boolean;
    edits: { id: string; path: string; remove: boolean }[];
    artifacts: Artifact[];
    taskId: string | null;
    queue: { taskId: string; text: string }[];
    recoveryError: string;
    deferred: {
      taskId: string;
      text: string;
      started?: boolean;
      created: number;
    }[];
    recent: {
      artifacts?: Artifact[];
      taskId: string;
      status: string;
      text: string;
      steps: string[];
      changes: string[];
      verification: string;
      result: string;
      ended: number;
    }[];
    project: string;
    device?: string;
    status: string;
    qr: string;
    expires: number;
    fingerprint: string;
    origin: string;
    text: string;
    result: string;
    changes: string[];
    verification: string;
    steps: string[];
    review?: { id: string; path: string; diff: string };
  };
};
export function Remote() {
  const [snapshot, set] = useState<Snapshot>({ addresses: [] });
  const [host, select] = useState("");
  const [busy, wait] = useState(false);
  const connection = snapshot.connection;
  const refresh = async () => set(await call<Snapshot>("remoteStatus"));
  useEffect(() => {
    void refresh();
    return api.subscribe((e) => {
      if (e.type === "remote") void refresh();
    });
  }, []);
  const action = async (name: string, data?: unknown) => {
    wait(true);
    try {
      await call(name, data);
      await refresh();
    } finally {
      wait(false);
    }
  };
  if (!connection)
    return (
      <>
        <div className="line">
          <h2 className="grow">{tr("远程工作")}</h2>
          <button title={tr("刷新地址")} onClick={refresh}>
            <RefreshCw />
          </button>
        </div>
        <div className="line wrap entry">
          <select
            aria-label={tr("本机地址")}
            className="grow"
            value={host || snapshot.addresses[0]}
            onChange={(e) => select(e.target.value)}
          >
            {snapshot.addresses.map((ip) => (
              <option key={ip}>{ip}</option>
            ))}
          </select>
          <button
            disabled={busy || !snapshot.addresses.length}
            onClick={() =>
              action("remoteStart", {
                host: host || snapshot.addresses[0],
                personal: true,
              })
            }
          >
            {tr("仅个人问答")}
          </button>
          <button
            className="primary"
            disabled={busy || !snapshot.addresses.length}
            onClick={() =>
              action("remoteStart", { host: host || snapshot.addresses[0] })
            }
          >
            <FolderOpen />
            {tr("选择项目并开启配对")}
          </button>
          <button
            disabled={busy || !snapshot.addresses.length}
            onClick={() =>
              action("remoteStart", {
                host: host || snapshot.addresses[0],
                create: true,
              })
            }
          >
            <FolderPlus />
            {tr("新建 Node 项目")}
          </button>
        </div>
        {!snapshot.addresses.length && (
          <p>{tr("未检测到可用的局域网或私人网络地址")}</p>
        )}
      </>
    );
  const review = connection.review;
  return (
    <>
      <div className="line wrap">
        <h2 className="grow">
          {connection.project} · {tr(connection.status)}
        </h2>
        <button onClick={() => action("remoteStop")}>
          <Unplug />
          {tr("关闭远程工作")}
        </button>
      </div>
      {connection.device ? (
        <small>
          {tr("已连接 ·")} {connection.device}
        </small>
      ) : (
        <>
          <p>
            {tr("用 AI Assistant 的「电脑」页扫码，或使用手机浏览器配对。")}
          </p>
          <img
            width="240"
            height="240"
            src={connection.qr}
            alt={tr("配对二维码")}
          />
          <p>
            {connection.origin} {tr("· 配对有效期至")}{" "}
            {new Date(connection.expires).toLocaleTimeString(locale)}
          </p>
          <small>SHA-256 · {connection.fingerprint}</small>
        </>
      )}
      {connection.recoveryError && (
        <p role="alert">{connection.recoveryError}</p>
      )}
      {connection.deferred.length > 0 && (
        <h3>
          {tr("待核对任务 ·")} {connection.deferred.length}
        </h3>
      )}
      {connection.deferred.map((job) => (
        <details key={job.taskId}>
          <summary className="prose-text">
            {new Date(job.created).toLocaleString(locale)} ·{" "}
            {job.started ? tr("执行中断，可能已有改动") : tr("排队中断")} ·{" "}
            {job.text.slice(0, 60)}
          </summary>
          <pre className="prose-text">{job.text}</pre>
          <div className="line wrap">
            <button
              disabled={
                busy ||
                !connection.device ||
                [
                  "执行中",
                  "构建中",
                  "等待审批",
                  "测试中",
                  "等待 Mac 确认",
                ].includes(connection.status)
              }
              title={
                connection.device ? tr("核对后重新执行") : tr("等待设备配对")
              }
              onClick={() => action("remoteRecover", { id: job.taskId })}
            >
              <Play />
              {tr("重新执行")}
            </button>
            <button
              disabled={busy}
              title={tr("丢弃恢复记录")}
              onClick={() =>
                action("remoteRecover", { id: job.taskId, discard: true })
              }
            >
              <Trash2 />
              {tr("丢弃记录")}
            </button>
          </div>
        </details>
      ))}
      <p className="prose-text">{connection.text}</p>
      {connection.github && <GitHub key={connection.origin} />}
      {connection.steps.length > 0 && (
        <details>
          <summary>
            {tr("执行日志 ·")} {connection.steps.length}
          </summary>
          <pre className="prose-text">{connection.steps.join("\n")}</pre>
        </details>
      )}
      {review && (
        <>
          <h2>{review.path}</h2>
          <pre className="prose-text">{review.diff}</pre>
          <div className="line">
            <button
              className="primary"
              onClick={() =>
                action("remoteReview", { id: review.id, allow: true })
              }
            >
              <Check />
              {tr("允许本次写入")}
            </button>
            <button
              onClick={() =>
                action("remoteReview", { id: review.id, allow: false })
              }
            >
              <X />
              {tr("拒绝")}
            </button>
          </div>
        </>
      )}
      {["执行中", "等待审批", "测试中", "构建中", "等待 Mac 确认"].includes(
        connection.status,
      ) && (
        <button
          disabled={busy}
          onClick={() => action("remoteCancel", { id: connection.taskId })}
        >
          <Square />
          {tr("取消任务")}
        </button>
      )}
      <p className="prose-text">{connection.result}</p>
      {connection.changes.length > 0 && (
        <small>
          {tr("已写入 ·")} {connection.changes.join("、")}
        </small>
      )}
      {connection.verification && (
        <pre className="prose-text">{connection.verification}</pre>
      )}
      {connection.artifacts.map((a) => (
        <pre className="prose-text" key={a.path}>
          {describeArtifact(a)}
        </pre>
      ))}
      {connection.edits.length > 0 && (
        <details>
          <summary>
            {tr("可撤销改动 ·")} {connection.edits.length}
          </summary>
          {connection.edits.map((edit, i) => (
            <div className="line" key={edit.id}>
              <p className="grow prose-text">
                {edit.remove ? tr("移除新建") : tr("恢复原文")} · {edit.path}
              </p>
              <button
                title={tr("查看撤销差异")}
                disabled={
                  busy ||
                  [
                    "执行中",
                    "构建中",
                    "等待审批",
                    "测试中",
                    "等待 Mac 确认",
                  ].includes(connection.status) ||
                  connection.edits.findIndex((e) => e.path === edit.path) !== i
                }
                onClick={() => action("remoteUndo", { id: edit.id })}
              >
                <Undo2 />
              </button>
            </div>
          ))}
        </details>
      )}
      {connection.queue.length > 0 && (
        <h3>
          {tr("排队中 ·")} {connection.queue.length}
        </h3>
      )}
      {connection.queue.map((job, index) => (
        <div className="line" key={job.taskId}>
          <p className="grow prose-text">
            {index + 1}. {job.text}
          </p>
          <button
            disabled={busy}
            title={tr("取消排队")}
            onClick={() => action("remoteCancel", { id: job.taskId })}
          >
            <X />
          </button>
        </div>
      ))}
      {connection.recent.length > 0 && (
        <h3>
          {tr("本次任务 ·")} {connection.recent.length}
        </h3>
      )}
      {connection.recent.map((job) => (
        <details key={job.taskId}>
          <summary className="prose-text">
            {new Date(job.ended).toLocaleTimeString(locale)} · {tr(job.status)}{" "}
            · {job.text.slice(0, 60)}
          </summary>
          <pre className="prose-text">
            {[
              job.text,
              ...job.steps,
              job.result,
              job.verification,
              ...(job.artifacts ?? []).map(describeArtifact),
              ...job.changes,
            ]
              .filter(Boolean)
              .join("\n")}
          </pre>
        </details>
      ))}
    </>
  );
}
