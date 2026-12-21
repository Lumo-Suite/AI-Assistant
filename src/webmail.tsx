import { tr, locale, LanguageSelect, useLanguage } from "./i18n";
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
  Cpu,
  Pencil,
  Star,
  Plug,
  Save,
  X,
  Laptop,
  CircleStop,
  Unplug,
  ExternalLink,
} from "lucide-react";
import "./webmail.css";
import { ImapFields } from "./ImapFields";

type Account = {
  clientId?: string;
  id: string;
  address: string;
  host: string;
  provider: string;
  revision: string;
};
type Model = {
  id: string;
  revision: string;
  url: string;
  model: string;
  vision: boolean;
  hasKey: boolean;
};
type State = {
  googleClientId: string;
  googleConfigured: boolean;
  microsoftClientId: string;
  accounts: Account[];
  providers: string[];
  expires: number;
  models: Model[];
  activeModel: string | null;
};
type RemoteJob = { taskId: string; type: string; created: number };
type Remote = {
  connection: string;
  project: string;
  device: string;
  expires: number;
  status: string;
  taskId: string | null;
  type: string | null;
  steps: number;
  recovery: number;
  recoveryError: boolean;
  queue: RemoteJob[];
  recent: { taskId: string; type: string; status: string; ended: number }[];
};
const modelStatus: Record<string, string> = {
  modelSave: "模型配置已保存",
  modelSelect: "已切换默认模型",
  modelRemove: "模型配置已删除",
};
let ticket = location.hash.slice(1);
history.replaceState(null, "", "/");
let session = "";
let ended = false;
function Page() {
  const language = useLanguage();
  const [state, set] = useState<State>();
  const [closed, close] = useState(false);
  const [busy, wait] = useState(false);
  const [editing, edit] = useState<Account>();
  const [newProvider, chooseProvider] = useState("Gmail");
  const provider = editing?.provider ?? newProvider;
  const outlook = provider === "Outlook / Microsoft 365";
  const [googleMode, setGoogleMode] = useState(false);
  const google = provider === "Gmail" && (googleMode || !!editing?.clientId);
  const service = google ? "Google" : "Microsoft";
  const [login, setLogin] = useState("");
  const [view, switchView] = useState("邮箱管理");
  useEffect(() => {
    document.title = tr(view) + " · AI Assistant";
  }, [view, language]);
  const [remote, updateRemote] = useState<Remote | null>();
  const [profile, select] = useState<Model>();
  const [message, show] = useState("");
  const [error, warn] = useState("");
  function finish() {
    ended = true;
    ticket = session = "";
    setLogin("");
    set(undefined);
    updateRemote(undefined);
    edit(undefined);
    select(undefined);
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
      if (result.pending) return;
      if (op === "mailLoginStatus" || op === "mailLoginCancel") setLogin("");
      if ("remote" in result) {
        updateRemote(result.remote);
        if (!response.ok) warn(result.error);
        else if (op === "remoteCancel") show("已提交取消请求");
        else if (op === "remoteStop") show("远程工作已关闭");
        return;
      }
      if (!response.ok) return warn(result.error);
      if (op === "mailLoginStart") return setLogin(result.url);
      if (op === "open") session = result.session;
      if (op === "modelTest") return show("连接成功");
      const { accounts, providers, expires, models, activeModel } = result;
      set({
        accounts,
        providers,
        expires,
        models,
        activeModel,
        microsoftClientId: result.microsoftClientId,
        googleClientId: result.googleClientId,
        googleConfigured: result.googleConfigured,
      });
      setGoogleMode(false);
      chooseProvider(providers[0]);
      edit(undefined);
      select(undefined);
      show(
        op === "add" || result.connected
          ? "邮箱已连接"
          : op === "update"
            ? "授权已更新"
            : op === "remove"
              ? "本机连接已移除"
              : (modelStatus[op] ?? ""),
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
  useEffect(() => {
    if (view !== "远程工作" || !state || busy) return;
    const timer = setTimeout(() => void send("remoteStatus"), 5000);
    return () => clearTimeout(timer);
  }, [view, state, busy]);
  useEffect(() => {
    if (!login || busy) return;
    const timer = setTimeout(() => void send("mailLoginStatus"), 1500);
    return () => clearTimeout(timer);
  }, [login, busy]);
  function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget;
    const values = Object.fromEntries(new FormData(form));
    if (outlook || google) {
      if (
        editing &&
        !confirm(
          tr("重新登录成功后会关闭旧连接并清空尚未保存的回复，确认继续？"),
        )
      )
        return;
      const input = form.elements.namedItem(
        "clientSecret",
      ) as HTMLInputElement | null;
      if (input) input.value = "";
      void send("mailLoginStart", {
        ...values,
        provider,
        id: editing?.id,
        revision: editing?.revision,
      });
      return;
    }
    if (
      (editing || provider === "自定义 IMAP") &&
      !confirm(
        tr("向") +
          " " +
          (editing?.host ?? String(values.host).trim().toLowerCase()) +
          tr("（TLS 993）提交") +
          " " +
          values.address +
          " " +
          tr("的授权码进行验证？") +
          (editing
            ? tr("更新成功后会关闭该邮箱的旧连接，清空桌面端尚未保存的回复。")
            : ""),
      )
    )
      return;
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
          <LanguageSelect />
          {state && (
            <button onClick={() => send("close")}>
              <LogOut />
              {tr("结束管理")}
            </button>
          )}
        </div>
      </header>
      <main>
        {!state ? (
          <section role="status">
            <h1>{closed ? tr("管理已结束") : tr("正在连接桌面端")}</h1>
            {closed && <p>{tr("请从桌面端「设置」重新打开本机管理。")}</p>}
          </section>
        ) : (
          <>
            <div className="bar">
              <h1>{tr("本机管理")}</h1>
              <small>
                <Monitor />
                {tr("仅本机 ·")}{" "}
                {new Date(state.expires).toLocaleTimeString(locale, {
                  hour: "2-digit",
                  minute: "2-digit",
                })}{" "}
                {tr("到期")}
              </small>
            </div>
            <nav aria-label={tr("管理项目")}>
              {["邮箱管理", "模型服务", "远程工作"].map((value) => (
                <button
                  key={String(value)}
                  aria-pressed={view === value}
                  disabled={busy || !!login}
                  onClick={() => {
                    if (value === view) return;
                    switchView(value);
                    setGoogleMode(false);
                    chooseProvider(state.providers[0]);
                    edit(undefined);
                    select(undefined);
                    warn("");
                    show("");
                    updateRemote(undefined);
                    if (value === "远程工作") void send("remoteStatus");
                  }}
                >
                  {value === "邮箱管理" ? (
                    <Mail />
                  ) : value === "模型服务" ? (
                    <Cpu />
                  ) : (
                    <Laptop />
                  )}
                  {tr(value)}
                </button>
              ))}
            </nav>
            {view === "远程工作" ? (
              <RemotePanel
                remote={remote}
                busy={busy}
                message={message}
                error={error}
                send={send}
              />
            ) : view === "模型服务" ? (
              <div className="layout">
                <section>
                  <div className="bar heading">
                    <h2>
                      {tr("模型列表 ·")} {state.models.length}
                    </h2>
                    <button
                      disabled={busy}
                      title={tr("刷新列表")}
                      onClick={() => send("list")}
                    >
                      <RefreshCw />
                    </button>
                  </div>
                  {!state.models.length && (
                    <div className="empty">
                      <Cpu />
                      {tr("暂无模型")}
                    </div>
                  )}
                  {state.models.map((m) => (
                    <div key={m.id} className="row">
                      <Cpu />
                      <div className="identity">
                        <b>{m.model}</b>
                        <small>{m.url}</small>
                        <small>
                          {m.vision ? tr("文字与图片") : tr("文字")} ·{" "}
                          {m.hasKey ? tr("已保存密钥") : tr("无密钥")}
                        </small>
                      </div>
                      {state.activeModel === m.id ? (
                        <small className="default">
                          <Star />
                          {tr("默认")}
                        </small>
                      ) : (
                        <button
                          disabled={busy}
                          onClick={() => {
                            if (
                              confirm(
                                tr("将") +
                                  " " +
                                  m.model +
                                  " " +
                                  tr("设为默认模型？后续请求将发送到") +
                                  " " +
                                  m.url,
                              )
                            )
                              void send("modelSelect", {
                                id: m.id,
                                revision: m.revision,
                                activeModel: state.activeModel,
                              });
                          }}
                        >
                          <Star />
                          {tr("设为默认")}
                        </button>
                      )}
                      <button
                        title={tr("编辑模型")}
                        disabled={busy}
                        onClick={() => {
                          select(m);
                          show("");
                          warn("");
                        }}
                      >
                        <Pencil />
                      </button>
                      <button
                        title={tr("删除模型")}
                        disabled={busy}
                        onClick={() => {
                          if (
                            confirm(
                              tr("删除") +
                                " " +
                                m.model +
                                " " +
                                tr("和本机保存的密钥？"),
                            )
                          )
                            void send("modelRemove", {
                              id: m.id,
                              revision: m.revision,
                              activeModel: state.activeModel,
                            });
                        }}
                      >
                        <Trash2 />
                      </button>
                    </div>
                  ))}
                </section>
                <ModelForm
                  key={profile?.revision ?? state.models.length}
                  profile={profile}
                  busy={busy}
                  active={state.activeModel}
                  reset={() => {
                    warn("");
                    show("");
                  }}
                  cancel={() => {
                    select(undefined);
                    warn("");
                    show("");
                  }}
                  send={send}
                  message={message}
                  error={error}
                />
              </div>
            ) : (
              <div className="layout">
                <section>
                  <div className="bar heading">
                    <h2>
                      {tr("已连接邮箱 ·")} {state.accounts.length}
                    </h2>
                    <button
                      title={tr("刷新列表")}
                      disabled={busy || !!login}
                      onClick={() => send("list")}
                    >
                      <RefreshCw />
                    </button>
                  </div>
                  {!state.accounts.length && (
                    <div className="empty">
                      <Inbox />
                      {tr("暂无已连接的 IMAP 邮箱")}
                    </div>
                  )}
                  {state.accounts.map((a) => (
                    <div key={a.id} className="row">
                      <Mail />
                      <div className="identity">
                        <b>{a.address}</b>
                        <small>
                          {a.provider === "自定义 IMAP" ? a.host : a.provider}
                          {a.clientId && " · OAuth"}
                        </small>
                        {a.provider === "Gmail" && a.clientId && (
                          <a
                            href="https://myaccount.google.com/connections"
                            target="_blank"
                            rel="noreferrer"
                          >
                            {tr("管理 Google 授权")}
                          </a>
                        )}
                      </div>
                      {state.providers.includes(a.provider) && (
                        <button
                          title={tr("更新授权")}
                          disabled={busy || !!login}
                          onClick={() => {
                            edit(a);
                            setGoogleMode(false);
                            warn("");
                            show("");
                          }}
                        >
                          <KeyRound />
                          {tr("更新授权")}
                        </button>
                      )}
                      <button
                        title={tr("移除连接")}
                        disabled={busy || !!login}
                        onClick={() => {
                          if (
                            confirm(
                              tr("移除本机连接") +
                                " " +
                                a.address +
                                "（" +
                                a.host +
                                "）" +
                                tr(
                                  "？桌面端该邮箱尚未保存的回复将清空。邮箱原件和服务商授权保持不变。",
                                ),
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
                  {message && <p role="status">{tr(message)}</p>}
                </section>
                <form
                  key={editing?.revision ?? state.accounts.length}
                  onSubmit={submit}
                  autoComplete="off"
                >
                  <h2>{editing ? tr("更新授权") : tr("添加邮箱")}</h2>
                  <fieldset disabled={busy || !!login}>
                    <label>
                      {tr("邮件服务")}
                      <select
                        name="provider"
                        value={provider}
                        onChange={(e) => {
                          chooseProvider(e.target.value);
                          setGoogleMode(false);
                          warn("");
                          show("");
                        }}
                        disabled={!!editing}
                      >
                        {state.providers.map((name) => (
                          <option key={name} value={name}>
                            {tr(name)}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label>
                      {tr("邮箱地址")}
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
                    {provider === "Gmail" && !editing?.clientId && (
                      <label>
                        {tr("登录方式")}
                        <select
                          value={googleMode ? "google" : "password"}
                          onChange={(e) => {
                            setGoogleMode(e.target.value === "google");
                            warn("");
                            show("");
                          }}
                        >
                          <option value="password">{tr("应用专用密码")}</option>
                          <option value="google">{tr("Google 登录")}</option>
                        </select>
                      </label>
                    )}
                    {google ? (
                      <GoogleFields account={editing} state={state} />
                    ) : outlook ? (
                      <label>
                        {tr("Microsoft 应用 ID")}
                        <input
                          name="clientId"
                          required
                          maxLength={36}
                          defaultValue={
                            editing?.clientId || state.microsoftClientId
                          }
                          placeholder={tr("Entra 公共客户端 ID")}
                        />
                      </label>
                    ) : (
                      <ImapFields
                        key={provider}
                        provider={provider}
                        savedHost={editing?.host}
                      />
                    )}
                    <small>
                      <LockKeyhole />
                      {tr("IMAP · TLS 993 · 系统钥匙串加密")}
                    </small>
                    {error && <p role="alert">{error}</p>}
                    {!login && (
                      <div className="buttons">
                        {editing && (
                          <button
                            type="button"
                            onClick={() => {
                              edit(undefined);
                              setGoogleMode(false);
                              warn("");
                            }}
                          >
                            {tr("取消")}
                          </button>
                        )}
                        <button className="primary">
                          {editing ? <Check /> : <Plus />}
                          {busy
                            ? tr("处理中")
                            : outlook || google
                              ? tr("准备") + " " + service + " " + tr("登录")
                              : editing
                                ? tr("验证并更新")
                                : tr("验证并添加")}
                        </button>
                      </div>
                    )}
                  </fieldset>
                  {login && (
                    <>
                      <p role="status">
                        {tr("等待")} {service} {tr("授权")}
                      </p>
                      <div className="buttons">
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => send("mailLoginCancel")}
                        >
                          <X />
                          {tr("取消登录")}
                        </button>
                        <button
                          type="button"
                          className="primary"
                          onClick={() =>
                            window.open(login, "_blank", "noopener,noreferrer")
                          }
                        >
                          <ExternalLink />
                          {tr("登录")} {service}
                        </button>
                      </div>
                    </>
                  )}
                </form>
              </div>
            )}
          </>
        )}
      </main>
    </>
  );
}
function GoogleFields({ account, state }: { account?: Account; state: State }) {
  const [id, setId] = useState(account?.clientId || state.googleClientId);
  const saved =
    !!id &&
    (id === account?.clientId ||
      (id === state.googleClientId && state.googleConfigured));
  return (
    <>
      <label>
        {tr("Google 桌面客户端 ID")}
        <input
          name="clientId"
          value={id}
          onChange={(e) => setId(e.target.value.trim())}
          maxLength={256}
          required
          placeholder="…apps.googleusercontent.com"
        />
      </label>
      <label>
        {tr("Google 客户端密钥")}
        <input
          key={id}
          type="password"
          name="clientSecret"
          autoComplete="new-password"
          maxLength={512}
          required={!saved}
          placeholder={
            saved ? tr("留空使用已有配置") : tr("桌面应用客户端密钥")
          }
        />
      </label>
      <small>
        {tr("Google IMAP 授权范围包括读取、撰写、发送及永久删除所有邮件。")}
      </small>
    </>
  );
}
function RemotePanel({
  remote: r,
  busy,
  message,
  error,
  send,
}: {
  remote?: Remote | null;
  busy: boolean;
  message: string;
  error: string;
  send: (op: string, fields?: object) => Promise<void>;
}) {
  const label = (type: string | null) =>
    tr(
      {
        verify: "项目测试",
        build: "项目构建",
        table: "网页表格",
        start: "项目任务",
      }[type ?? ""] ?? "任务",
    );
  const time = (stamp: number) => new Date(stamp).toLocaleTimeString(locale);
  function cancel(taskId: string, queued: boolean) {
    if (
      !r ||
      !confirm(
        tr("取消") +
          " " +
          (queued ? tr("排队任务") : tr("运行中任务")) +
          " " +
          taskId.slice(0, 8) +
          tr("？已完成的改动会保留。"),
      )
    )
      return;
    void send("remoteCancel", {
      connection: r.connection,
      device: r.device,
      taskId,
      queued,
    });
  }
  return (
    <section className="remote">
      <div className="bar heading">
        <h2>{tr("本机远程工作")}</h2>
        <button
          title={tr("刷新远程状态")}
          disabled={busy}
          onClick={() => send("remoteStatus")}
        >
          <RefreshCw />
        </button>
      </div>
      {error && <p role="alert">{error}</p>}
      {message && <p role="status">{tr(message)}</p>}
      {!r ? (
        <div className="empty">
          <Laptop />
          {r === null ? tr("远程工作未开启") : tr("正在读取连接")}
        </div>
      ) : (
        <>
          <div className="row">
            <Laptop />
            <div className="identity">
              <b>{r.project}</b>
              <small>
                {r.device
                  ? tr("已配对 ·") + " " + r.device
                  : r.expires > Date.now()
                    ? tr("等待配对 ·") +
                      " " +
                      time(r.expires) +
                      " " +
                      tr("到期")
                    : tr("配对已过期")}
              </small>
            </div>
            <button
              disabled={busy}
              onClick={() => {
                if (
                  confirm(
                    tr("关闭") +
                      " " +
                      r.project +
                      " " +
                      tr("的远程工作？将断开连接并取消当前任务及") +
                      " " +
                      r.queue.length +
                      " " +
                      tr(
                        "项排队任务。已写入的文件会保留，本次撤销记录将清空。",
                      ),
                  )
                )
                  void send("remoteStop", {
                    connection: r.connection,
                    device: r.device,
                    taskId: r.taskId,
                    queue: r.queue.map((j) => j.taskId),
                  });
              }}
            >
              <Unplug />
              {tr("关闭远程工作")}
            </button>
          </div>
          {r.recoveryError && (
            <p role="alert">{tr("恢复记录保存失败，请在桌面端核对")}</p>
          )}
          <h2 className="heading">
            {tr("当前状态 ·")} {tr(r.status)}
          </h2>
          {r.taskId && (
            <div className="row">
              <div className="identity">
                <b>
                  {label(r.type)} · {r.taskId.slice(0, 8)}
                </b>
                <small>
                  {tr("已记录")} {r.steps} {tr("步")}
                </small>
              </div>
              <button disabled={busy} onClick={() => cancel(r.taskId!, false)}>
                <CircleStop />
                {tr("取消任务")}
              </button>
            </div>
          )}
          <h2 className="heading">
            {tr("排队")} {r.queue.length} {tr("项 · 待恢复")} {r.recovery}{" "}
            {tr("项")}
          </h2>
          {r.queue.map((job, i) => (
            <div className="row" key={job.taskId}>
              <div className="identity">
                <b>
                  {i + 1}. {label(job.type)} · {job.taskId.slice(0, 8)}
                </b>
                <small>{time(job.created)}</small>
              </div>
              <button disabled={busy} onClick={() => cancel(job.taskId, true)}>
                <CircleStop />
                {tr("取消排队")}
              </button>
            </div>
          ))}
          {r.recent.length > 0 && <h2 className="heading">{tr("最近结果")}</h2>}
          {r.recent.map((job) => (
            <div className="row" key={job.taskId}>
              <div className="identity">
                <b>
                  {label(job.type)} · {job.taskId.slice(0, 8)}
                </b>
                <small>{time(job.ended)}</small>
              </div>
              <span>{tr(job.status)}</span>
            </div>
          ))}
        </>
      )}
    </section>
  );
}
function ModelForm({
  profile,
  busy,
  active,
  reset,
  cancel,
  send,
  message,
  error,
}: {
  profile?: Model;
  busy: boolean;
  active: string | null;
  reset: () => void;
  cancel: () => void;
  send: (op: string, fields: object) => Promise<void>;
  message: string;
  error: string;
}) {
  const [address, setAddress] = useState(profile?.url ?? "");
  const [clearKey, clear] = useState(false);
  const changed = profile && address.trim().replace(/\/+$/, "") !== profile.url;
  function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget;
    const data = Object.fromEntries(new FormData(form));
    const test =
      (e.nativeEvent as SubmitEvent).submitter?.getAttribute("value") ===
      "test";
    if (
      test &&
      !confirm(
        tr("向") +
          " " +
          address +
          " " +
          tr("发送一条 Reply OK 测试请求？服务商可能计费。"),
      )
    )
      return;
    if (
      !test &&
      (active === null || profile?.id === active) &&
      !confirm(
        tr("默认模型将使用") +
          " " +
          data.model +
          tr("，后续请求将发送到") +
          " " +
          address +
          tr("。确认保存？"),
      )
    )
      return;
    const fields = {
      ...data,
      id: profile?.id,
      revision: profile?.revision,
      activeModel: active,
      clearKey: clearKey || !!changed,
      vision: data.vision === "on",
    };
    void send(test ? "modelTest" : "modelSave", fields);
  }
  return (
    <form onSubmit={submit} autoComplete="off" onChange={reset}>
      <h2>{profile ? tr("编辑模型") : tr("添加模型")}</h2>
      <fieldset disabled={busy}>
        <label>
          {tr("服务地址")}
          <input
            name="url"
            type="url"
            required
            maxLength={1024}
            value={address}
            onChange={(e) => setAddress(e.target.value)}
            placeholder="https://api.example.com/v1"
          />
        </label>
        <label>
          {tr("模型名称")}
          <input
            name="model"
            defaultValue={profile?.model}
            required
            maxLength={200}
          />
        </label>
        <label>
          API Key
          <input
            key={address + String(clearKey)}
            name="key"
            type="password"
            autoComplete="new-password"
            maxLength={2048}
            disabled={clearKey}
            placeholder={
              profile?.hasKey && !changed ? tr("留空保留现有密钥") : tr("可选")
            }
          />
        </label>
        {profile?.hasKey &&
          (changed ? (
            <small>{tr("地址已变更，原密钥不会沿用")}</small>
          ) : (
            <label className="check">
              <input
                type="checkbox"
                checked={clearKey}
                onChange={(e) => clear(e.target.checked)}
              />
              {tr("清除已保存的密钥")}
            </label>
          ))}
        <label className="check">
          <input
            name="vision"
            type="checkbox"
            defaultChecked={profile?.vision}
          />
          {tr("支持图片输入")}
        </label>
        {message && <p role="status">{tr(message)}</p>}
        {error && <p role="alert">{error}</p>}
        <div className="buttons">
          {profile && (
            <button type="button" title={tr("取消编辑")} onClick={cancel}>
              <X />
            </button>
          )}
          <button type="submit" value="test">
            <Plug />
            {tr("测试连接")}
          </button>
          <button className="primary" type="submit" value="save">
            <Save />
            {tr("保存")}
          </button>
        </div>
      </fieldset>
    </form>
  );
}
createRoot(document.getElementById("root")!).render(<Page />);
