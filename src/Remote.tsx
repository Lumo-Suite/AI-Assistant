import { useEffect, useState } from "react";
import { call, api } from "./api";
import { FolderOpen, Unplug, Check, X, RefreshCw, Square } from "lucide-react";
type Snapshot = {
  addresses: string[];
  connection?: {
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
          <h2 className="grow">远程工作</h2>
          <button title="刷新地址" onClick={refresh}>
            <RefreshCw />
          </button>
        </div>
        <div className="line wrap entry">
          <select
            aria-label="本机地址"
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
            仅个人问答
          </button>
          <button
            className="primary"
            disabled={busy || !snapshot.addresses.length}
            onClick={() =>
              action("remoteStart", { host: host || snapshot.addresses[0] })
            }
          >
            <FolderOpen />
            选择项目并开启配对
          </button>
        </div>
        {!snapshot.addresses.length && (
          <p>未检测到可用的局域网或私人网络地址</p>
        )}
      </>
    );
  const review = connection.review;
  return (
    <>
      <div className="line wrap">
        <h2 className="grow">
          {connection.project} · {connection.status}
        </h2>
        <button onClick={() => action("remoteStop")}>
          <Unplug />
          关闭远程工作
        </button>
      </div>
      {connection.device ? (
        <small>已连接 · {connection.device}</small>
      ) : (
        <>
          <p>用 AI Assistant 的「电脑」页扫码，或使用手机浏览器配对。</p>
          <img width="240" height="240" src={connection.qr} alt="配对二维码" />
          <p>
            {connection.origin} · 配对有效期至{" "}
            {new Date(connection.expires).toLocaleTimeString()}
          </p>
          <small>SHA-256 · {connection.fingerprint}</small>
        </>
      )}
      <p className="prose-text">{connection.text}</p>
      <small>{connection.steps.slice(-5).join(" · ")}</small>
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
              允许本次写入
            </button>
            <button
              onClick={() =>
                action("remoteReview", { id: review.id, allow: false })
              }
            >
              <X />
              拒绝
            </button>
          </div>
        </>
      )}
      {["执行中", "等待审批", "测试中", "等待 Mac 确认"].includes(
        connection.status,
      ) && (
        <button onClick={() => action("remoteCancel")}>
          <Square />
          取消任务
        </button>
      )}
      <p className="prose-text">{connection.result}</p>
      {connection.changes.length > 0 && (
        <small>已写入 · {connection.changes.join("、")}</small>
      )}
      {connection.verification && (
        <pre className="prose-text">{connection.verification}</pre>
      )}
    </>
  );
}
