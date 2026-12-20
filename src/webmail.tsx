import { createRoot } from "react-dom/client";
import { useState, useEffect, type FormEvent } from "react";
import {
  Mail,
  Monitor,
  KeyRound,
  Trash2,
  Plus,
  Check,
  RefreshCw,
  LogOut,
  LockKeyhole,
  Inbox,
} from "lucide-react";
import "./webmail.css";

type Account = {
  id: string;
  address: string;
  provider: string;
  revision: string;
};
type State = { accounts: Account[]; providers: string[]; expires: number };
let ticket = location.hash.slice(1);
history.replaceState(null, "", "/");
let session = "";
let ended = false;
function Page() {
  const [state, set] = useState<State>();
  const [closed, close] = useState(false);
  const [busy, wait] = useState(false);
  const [editing, edit] = useState<Account>();
  const [message, show] = useState("");
  const [error, warn] = useState("");
  function finish() {
    ended = true;
    ticket = session = "";
    set(undefined);
    edit(undefined);
    close(true);
  }
  async function send(op: string, fields: object = {}) {
    if (ended || (busy && op !== "close")) return;
    wait(true);
    warn("");
    show("");
    try {
      const request = fetch("/mail", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          ...(session ? { Authorization: "Bearer " + session } : {}),
        },
        body: JSON.stringify({ op, ...fields }),
        keepalive: op === "close",
        credentials: "omit",
      });
      ticket = "";
      if (op === "close") finish();
      const response = await request;
      if (ended) return;
      if (response.status === 403) return finish();
      const result = await response.json();
      if (ended) return;
      if (!response.ok) return warn(result.error);
      if (op === "open") session = result.session;
      const { accounts, providers, expires } = result;
      set({ accounts, providers, expires });
      edit(undefined);
      show(
        op === "add"
          ? "邮箱已连接"
          : op === "update"
            ? "授权已更新"
            : op === "remove"
              ? "本机连接已移除"
              : "",
      );
    } catch {
      finish();
    } finally {
      wait(false);
    }
  }
  useEffect(() => {
    if (!ticket) finish();
    else void send("open", { ticket });
    const hide = () => {
      if (!ended) void send("close");
    };
    window.addEventListener("pagehide", hide);
    return () => window.removeEventListener("pagehide", hide);
  }, []);
  useEffect(() => {
    if (!state) return;
    const timer = setTimeout(finish, Math.max(0, state.expires - Date.now()));
    async function check() {
      if (ended) return;
      try {
        const response = await fetch("/mail", {
          method: "POST",
          credentials: "omit",
          headers: {
            "Content-Type": "application/json",
            Authorization: "Bearer " + session,
          },
          body: JSON.stringify({ op: "ping" }),
        });
        if (!response.ok) finish();
      } catch {
        finish();
      }
    }
    const poll = setInterval(check, 5000);
    window.addEventListener("focus", check);
    return () => {
      clearTimeout(timer);
      clearInterval(poll);
      window.removeEventListener("focus", check);
    };
  }, [state]);
  function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget;
    const values = Object.fromEntries(new FormData(form));
    (form.elements.namedItem("password") as HTMLInputElement).value = "";
    void send(editing ? "update" : "add", { ...values, ...editing });
  }
  return (
    <>
      <header>
        <div className="bar">
          <strong>
            <Mail /> AI Assistant
          </strong>
          {state && (
            <button onClick={() => send("close")}>
              <LogOut />
              结束管理
            </button>
          )}
        </div>
      </header>
      <main>
        {!state ? (
          <section role="status">
            <h1>{closed ? "管理已结束" : "正在连接桌面端"}</h1>
            {closed && <p>请从桌面端「设置」重新打开邮箱管理。</p>}
          </section>
        ) : (
          <>
            <div className="bar">
              <h1>邮箱管理</h1>
              <small>
                <Monitor />
                仅本机 ·{" "}
                {new Date(state.expires).toLocaleTimeString("zh-CN", {
                  hour: "2-digit",
                  minute: "2-digit",
                })}{" "}
                到期
              </small>
            </div>
            <div className="layout">
              <section>
                <div className="bar heading">
                  <h2>已连接邮箱 · {state.accounts.length}</h2>
                  <button
                    title="刷新列表"
                    disabled={busy}
                    onClick={() => send("list")}
                  >
                    <RefreshCw />
                  </button>
                </div>
                {!state.accounts.length && (
                  <div className="empty">
                    <Inbox />
                    暂无已连接的 IMAP 邮箱
                  </div>
                )}
                {state.accounts.map((a) => (
                  <div key={a.id} className="row">
                    <Mail />
                    <div className="identity">
                      <b>{a.address}</b>
                      <small>{a.provider}</small>
                    </div>
                    {state.providers.includes(a.provider) && (
                      <button
                        title="更新授权"
                        disabled={busy}
                        onClick={() => {
                          edit(a);
                          warn("");
                          show("");
                        }}
                      >
                        <KeyRound />
                        更新授权
                      </button>
                    )}
                    <button
                      title="移除连接"
                      disabled={busy}
                      onClick={() => {
                        if (
                          confirm(
                            "移除本机连接 " +
                              a.address +
                              "？邮箱原件和服务商授权保持不变。",
                          )
                        )
                          void send("remove", {
                            id: a.id,
                            revision: a.revision,
                          });
                      }}
                    >
                      <Trash2 />
                    </button>
                  </div>
                ))}
                {message && <p role="status">{message}</p>}
              </section>
              <form
                key={editing?.revision ?? state.accounts.length}
                onSubmit={submit}
                autoComplete="off"
              >
                <h2>{editing ? "更新授权" : "添加邮箱"}</h2>
                <fieldset disabled={busy}>
                  <label>
                    邮件服务
                    <select
                      name="provider"
                      defaultValue={editing?.provider}
                      disabled={!!editing}
                    >
                      {state.providers.map((name) => (
                        <option key={name}>{name}</option>
                      ))}
                    </select>
                  </label>
                  <label>
                    邮箱地址
                    <input
                      type="email"
                      name="address"
                      placeholder="name@example.com"
                      defaultValue={editing?.address}
                      readOnly={!!editing}
                      maxLength={254}
                      required
                    />
                  </label>
                  <label>
                    应用专用密码或邮箱授权码
                    <input
                      type="password"
                      autoComplete="new-password"
                      name="password"
                      required
                      maxLength={1024}
                    />
                  </label>
                  <small>
                    <LockKeyhole />
                    IMAP · TLS 993 · 系统钥匙串加密
                  </small>
                  {error && <p role="alert">{error}</p>}
                  <div className="buttons">
                    {editing && (
                      <button
                        type="button"
                        onClick={() => {
                          edit(undefined);
                          warn("");
                        }}
                      >
                        取消
                      </button>
                    )}
                    <button className="primary">
                      {editing ? <Check /> : <Plus />}
                      {busy ? "处理中" : editing ? "验证并更新" : "验证并添加"}
                    </button>
                  </div>
                </fieldset>
              </form>
            </div>
          </>
        )}
      </main>
    </>
  );
}
createRoot(document.getElementById("root")!).render(<Page />);
