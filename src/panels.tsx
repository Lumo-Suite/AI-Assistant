import { useEffect, useState } from "react";
import {
  Check,
  Trash2,
  Pencil,
  Plus,
  ChevronLeft,
  ChevronRight,
  Pause,
  Play,
  Square,
  RotateCcw,
  FileText,
  Archive,
  ArchiveRestore,
  LockKeyhole,
  BookOpen,
  FolderOpen,
  Search,
  CalendarDays,
  AlarmClockPlus,
  MessagesSquare,
  Globe,
  CircleStop,
} from "lucide-react";
import {
  call,
  dateText,
  local,
  remove,
  type State,
  type Model,
  type Hit,
  type Entry,
  type Task,
} from "./api";
import { Reminder } from "./Reminder";
import * as Dialog from "@radix-ui/react-dialog";

export function Empty({ children }: { children: string }) {
  return <div className="empty">{children}</div>;
}
export function Delete({ id }: { id?: string }) {
  return (
    <button title="删除" onClick={() => remove(id)}>
      <Trash2 />
    </button>
  );
}
export function ModelEditor({ initial }: { initial?: Model }) {
  const [open, setOpen] = useState(false);
  const [form, set] = useState<Model>(
    initial || {
      url: "https://api.deepseek.com",
      model: "deepseek-chat",
      vision: false,
    },
  );
  const [status, message] = useState("");
  return (
    <Dialog.Root
      open={open}
      onOpenChange={(v) => {
        setOpen(v);
        message("");
        set({ ...form, key: "" });
      }}
    >
      <Dialog.Trigger asChild>
        <button
          className={initial ? "" : "primary"}
          title={initial ? "编辑模型" : "添加模型"}
        >
          {initial ? (
            <Pencil />
          ) : (
            <>
              <Plus />
              添加模型
            </>
          )}
        </button>
      </Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="overlay" />
        <Dialog.Content aria-describedby={undefined} className="modal">
          <Dialog.Title>{initial ? "编辑模型" : "添加模型"}</Dialog.Title>
          <form
            onSubmit={async (e) => {
              e.preventDefault();
              await call("model", form);
              setOpen(false);
              set({ ...form, key: "" });
            }}
          >
            <label>
              服务地址
              <input
                required
                type="url"
                value={form.url}
                onChange={(e) => set({ ...form, url: e.target.value })}
              />
            </label>
            <label>
              模型名称
              <input
                required
                value={form.model}
                onChange={(e) => set({ ...form, model: e.target.value })}
              />
            </label>
            <label>
              API Key
              <input
                type="password"
                autoComplete="off"
                placeholder={initial ? "留空保留现有密钥" : "可选"}
                value={form.key || ""}
                onChange={(e) => set({ ...form, key: e.target.value })}
              />
            </label>
            <label className="line">
              <input
                type="checkbox"
                checked={form.vision}
                onChange={(e) => set({ ...form, vision: e.target.checked })}
              />
              支持图片输入
            </label>
            <p role="status">{status}</p>
            <div className="line">
              <button
                type="button"
                onClick={async () => {
                  message("测试中…");
                  try {
                    message(await call<string>("test", form));
                  } catch (e) {
                    message(String(e));
                  }
                }}
              >
                测试连接
              </button>
              <span className="grow" />
              <Dialog.Close asChild>
                <button type="button">取消</button>
              </Dialog.Close>
              <button className="primary">保存</button>
            </div>
          </form>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
export function Settings({ state }: { state: State }) {
  const [voices, set] = useState<string[]>([]);
  useEffect(() => {
    call<string[]>("voices").then(set);
  }, []);
  const p = state.prefs;
  return (
    <>
      <div className="line">
        <h2 className="grow">本机网页管理</h2>
        {state.mailAdminOpen && (
          <button onClick={() => call("closeMailAdmin")}>
            <CircleStop />
            结束管理
          </button>
        )}
        <button onClick={() => call("mailAdmin")}>
          <Globe />
          {state.mailAdminOpen ? "重新打开" : "打开本机管理页"}
        </button>
      </div>
      <div className="line">
        <h2 className="grow">模型服务</h2>
        <ModelEditor />
      </div>
      {state.model.map((m) => (
        <div className="row" key={m.id}>
          <input
            type="radio"
            name="model"
            checked={state.active === m.id}
            onChange={() => call("prefs", { modelId: m.id })}
          />
          <div className="grow">
            {m.model}
            <small>{m.url}</small>
          </div>
          <ModelEditor initial={m} />
          <Delete id={m.id} />
        </div>
      ))}
      {state.login !== null && (
        <label className="row">
          登录时后台启动
          <input
            type="checkbox"
            checked={state.login}
            onChange={(event) => call("login", event.target.checked)}
          />
        </label>
      )}
      <h2>外观与声音</h2>
      <label className="row">
        主题
        <select
          value={p.theme}
          onChange={(e) => call("prefs", { theme: e.target.value })}
        >
          <option value="system">跟随系统</option>
          <option value="light">浅色</option>
          <option value="dark">深色</option>
        </select>
      </label>
      <label className="row">
        自动朗读回复
        <input
          type="checkbox"
          checked={p.speak}
          onChange={() => call("prefs", { speak: !p.speak })}
        />
      </label>
      <label className="row">
        声音
        <select
          value={p.voice}
          onChange={(e) => call("prefs", { voice: e.target.value })}
        >
          <option value="">系统默认</option>
          {voices.map((v, i) => (
            <option key={i}>{v}</option>
          ))}
        </select>
      </label>
      <label className="row">
        语速 · {p.rate}
        <input
          type="range"
          min="90"
          max="350"
          value={p.rate}
          onChange={(e) => call("prefs", { rate: +e.target.value })}
        />
      </label>
      <div className="line">
        <button onClick={() => call("speak", "你好，我是你的个人助理。")}>
          试听
        </button>
        <button onClick={() => call("speak", "")}>停止</button>
      </div>
    </>
  );
}
export function Tasks({
  tasks,
  open,
}: {
  tasks: Task[];
  open: (id: string) => void;
}) {
  return (
    <>
      {!tasks.length && <Empty>暂无任务</Empty>}
      {tasks.map((t) => (
        <div className="row" key={t.id}>
          <div className="grow">
            <button
              className="title"
              onClick={() => t.sessionId && open(t.sessionId)}
            >
              {t.text}
            </button>
            <small>
              {dateText(t.created)} · {t.status}
            </small>
            {t.steps.length > 0 && (
              <details>
                <summary>执行记录</summary>
                {t.steps.map((s, i) => (
                  <small key={i}>{s}</small>
                ))}
              </details>
            )}
            {t.error && <p className="error">{t.error}</p>}
          </div>
          {["等待执行", "执行中", "等待授权"].includes(t.status) && (
            <button title="暂停" onClick={() => call("pause", t)}>
              <Pause />
            </button>
          )}
          {["已取消", "失败", "已暂停"].includes(t.status) && (
            <button title="重新执行" onClick={() => call("retry", t)}>
              <RotateCcw />
            </button>
          )}
          {["等待执行", "执行中", "等待授权", "已暂停"].includes(t.status) ? (
            <button title="取消任务" onClick={() => call("cancel", t)}>
              <Square />
            </button>
          ) : (
            <Delete id={t.id} />
          )}
        </div>
      ))}
    </>
  );
}
export function Entries({
  entries,
  open,
}: {
  entries: Entry[];
  open?: (id: string) => void;
}) {
  return (
    <>
      {!entries.length && <Empty>暂无安排</Empty>}
      {entries.map((item) => (
        <div key={item.id} className="row">
          {item.auto ? (
            <button
              title={item.enabled ? "停用" : "启用"}
              onClick={() => call("toggle", item)}
            >
              {item.enabled ? <Pause /> : <Play />}
            </button>
          ) : (
            <input
              type="checkbox"
              aria-label={"完成 " + item.text}
              checked={item.done}
              onChange={() => call("toggle", item)}
            />
          )}
          <div className="grow">
            <span className={item.done ? "line-through" : ""}>{item.text}</span>
            <small>
              {!item.done && !item.auto && item.time <= Date.now() && (
                <span className="error">已到期 · </span>
              )}
              {dateText(item.time)} ·{" "}
              {item.repeat === "daily"
                ? "每天"
                : item.repeat === "weekly"
                  ? "每周"
                  : "单次"}
              {item.auto ? (item.enabled ? " · 已启用" : " · 已停用") : ""}
            </small>
          </div>
          {item.source && open && (
            <button
              title={
                item.source.startsWith("mail/") ? "查看原邮件" : "查看原对话"
              }
              onClick={() => open(item.source!)}
            >
              <MessagesSquare />
            </button>
          )}
          {!item.auto && !item.done && item.time <= Date.now() && (
            <button
              title="10 分钟后再提醒"
              onClick={() =>
                call("later", { ...item, until: Date.now() + 600000 })
              }
            >
              <AlarmClockPlus />
            </button>
          )}
          {!item.done && <Reminder entry={item} />}
          <Delete id={item.id} />
        </div>
      ))}
    </>
  );
}
export function Agenda({
  entries,
  auto = false,
  open,
  initialDate,
}: {
  open?: (id: string) => void;
  initialDate?: number;
  entries: Entry[];
  auto?: boolean;
}) {
  const [date, setDate] = useState(
    local(new Date(initialDate ?? Date.now() + 3600000)),
  );
  const [text, setText] = useState("");
  const [repeat, setRepeat] = useState(auto ? "daily" : "once");
  const selected = new Date(date);
  function change(days: number) {
    const d = new Date(date);
    d.setDate(d.getDate() + days);
    setDate(local(d));
  }
  return (
    <>
      {!auto && (
        <div className="week line">
          <button title="上周" onClick={() => change(-7)}>
            <ChevronLeft />
          </button>
          {Array.from({ length: 7 }, (_, i) => {
            const d = new Date(date),
              shift = i - ((selected.getDay() + 6) % 7);
            d.setDate(d.getDate() + shift);
            return (
              <button
                key={i}
                className={shift === 0 ? "selected" : ""}
                onClick={() => change(shift)}
              >
                <span>{"一二三四五六日"[i]}</span>
                <strong>{d.getDate()}</strong>
                {entries.some(
                  (x) =>
                    !x.auto &&
                    new Date(x.time).toDateString() === d.toDateString(),
                ) && <i />}
              </button>
            );
          })}
          <button title="下周" onClick={() => change(7)}>
            <ChevronRight />
          </button>
        </div>
      )}
      <form
        className="line wrap entry"
        onSubmit={async (e) => {
          e.preventDefault();
          await call("schedule", { text, time: +selected, repeat, auto });
          setText("");
        }}
      >
        <input
          placeholder={auto ? "定时执行的任务" : "添加提醒"}
          className="grow"
          required
          value={text}
          onChange={(e) => setText(e.target.value)}
        />
        <input
          type="datetime-local"
          value={date}
          required
          onChange={(e) => e.target.value && setDate(e.target.value)}
        />
        <select value={repeat} onChange={(e) => setRepeat(e.target.value)}>
          <option value="once">单次</option>
          <option value="daily">每天</option>
          <option value="weekly">每周</option>
        </select>
        <button className="primary">
          <Plus />
          添加
        </button>
      </form>
      {auto && (
        <button
          onClick={() => {
            setText("根据今天的待办和未完成的事项生成早间简报");
            setRepeat("daily");
            const time = new Date();
            time.setHours(8, 0, 0, 0);
            if (+time <= Date.now()) time.setDate(time.getDate() + 1);
            setDate(local(time));
          }}
        >
          <CalendarDays />
          每日早间简报
        </button>
      )}
      <h2>
        {auto
          ? "计划任务"
          : selected.toLocaleDateString("zh-CN", {
              month: "long",
              day: "numeric",
            })}
      </h2>
      <Entries
        open={open}
        entries={entries.filter(
          (e) =>
            e.auto === auto &&
            (auto ||
              new Date(e.time).toDateString() === selected.toDateString()),
        )}
      />
    </>
  );
}
export function Memories({ state }: { state: State }) {
  const [text, setText] = useState(""),
    [id, edit] = useState<string>(),
    [category, choose] = useState("偏好");
  return (
    <>
      <form
        className="line entry"
        onSubmit={async (e) => {
          e.preventDefault();
          await call("remember", { text, id, category });
          setText("");
          edit(undefined);
        }}
      >
        <select value={category} onChange={(e) => choose(e.target.value)}>
          {["偏好", "事实", "个人资料", "事件", "项目"].map((k) => (
            <option key={k}>{k}</option>
          ))}
        </select>
        <input
          className="grow"
          required
          placeholder="希望助理记住什么？"
          value={text}
          onChange={(e) => setText(e.target.value)}
        />
        <button className="primary">{id ? "保存" : "记住"}</button>
        {id && (
          <button
            type="button"
            onClick={() => {
              setText("");
              edit(undefined);
            }}
          >
            取消
          </button>
        )}
      </form>
      {state.memory.map((m) => (
        <div className="row" key={m.id}>
          <div className="grow">
            {m.text}
            <small>
              {m.category} · {m.source}
              {m.pending ? " · 待确认" : ""}
            </small>
            {m.conflict && (
              <small>
                将替换 {state.memory.find((x) => x.id === m.conflict)?.text}
              </small>
            )}
          </div>
          {m.pending && (
            <button onClick={() => call("accept", m)}>
              <Check />
              确认
            </button>
          )}
          <button
            title="编辑"
            onClick={() => {
              setText(m.text);
              choose(m.category);
              edit(m.id);
            }}
          >
            <Pencil />
          </button>
          <Delete id={m.id} />
        </div>
      ))}
      {!state.memory.length && <Empty>暂无记忆</Empty>}
    </>
  );
}
type LibraryDoc = State["doc"][number];
function DocumentRow({ doc }: { doc: LibraryDoc }) {
  const [preview, show] = useState<string>();
  const [error, warn] = useState("");
  const ref = { id: doc.id, revision: doc.revision };
  async function change(action: string, fields = {}) {
    if (
      action === "allow" &&
      !confirm(
        "允许助理引用《" +
          doc.name +
          "》？正文将加入本机全文索引，相关片段可能发往模型服务。",
      )
    )
      return;
    if (
      action === "archive" &&
      !confirm("归档《" + doc.name + "》并撤销引用？恢复后仍为私密。")
    )
      return;
    await call("changeDocument", { ...ref, action, ...fields });
    show(undefined);
  }
  return (
    <div className="row wrap">
      <FileText />
      <div className="grow">
        <button
          className="title"
          title="预览与编辑"
          onClick={async () => show(await call<string>("previewDocument", ref))}
        >
          {doc.name}
        </button>
        <small>
          {doc.category || "文档"} · {doc.size} 字符 ·{" "}
          {!doc.revision ? "迁移未完成" : doc.allowed ? "允许引用" : "私密"}
        </small>
      </div>
      {doc.revision && (
        <>
          {!doc.archived && (
            <button
              title={doc.allowed ? "撤销引用" : "允许引用"}
              onClick={() => change(doc.allowed ? "deny" : "allow")}
            >
              {doc.allowed ? <LockKeyhole /> : <BookOpen />}
              {doc.allowed ? "撤销引用" : "允许引用"}
            </button>
          )}
          <button
            title={doc.archived ? "恢复文档" : "归档文档"}
            onClick={() => change(doc.archived ? "restore" : "archive")}
          >
            {doc.archived ? <ArchiveRestore /> : <Archive />}
          </button>
        </>
      )}
      <Delete id={doc.id} />
      <Dialog.Root
        open={preview !== undefined}
        onOpenChange={(v) => {
          if (!v) {
            show(undefined);
            warn("");
          }
        }}
      >
        <Dialog.Portal>
          <Dialog.Overlay className="overlay" />
          <Dialog.Content
            className="modal document-preview"
            aria-describedby={undefined}
          >
            <Dialog.Title>预览与编辑</Dialog.Title>
            <form
              onSubmit={async (e) => {
                e.preventDefault();
                try {
                  await change(
                    "edit",
                    Object.fromEntries(new FormData(e.currentTarget)),
                  );
                } catch {
                  warn("保存失败，请检查名称和分类，或重新打开文档");
                }
              }}
            >
              <label>
                文档名称
                <input
                  required
                  name="name"
                  defaultValue={doc.name}
                  maxLength={255}
                />
              </label>
              <label>
                分类
                <input
                  required
                  name="category"
                  defaultValue={doc.category}
                  maxLength={32}
                />
              </label>
              <div className="prose-text">{preview}</div>
              {error && <p role="alert">{error}</p>}
              <div className="line">
                <Dialog.Close asChild>
                  <button type="button">关闭</button>
                </Dialog.Close>
                <button className="primary">
                  <Check />
                  保存
                </button>
              </div>
            </form>
          </Dialog.Content>
        </Dialog.Portal>
      </Dialog.Root>
    </div>
  );
}
export function Library({ state }: { state: State }) {
  const [query, search] = useState(""),
    [hits, set] = useState<Hit[]>([]);
  const [archived, archive] = useState(false);
  const [reports, report] = useState<string[]>([]);
  const enabled = !state.prefs.disabled?.includes("knowledge");
  const scope = state.doc.filter((d) => !!d.archived === archived);
  const shown = scope.filter((d) =>
    [d.name, d.category]
      .join(" ")
      .toLowerCase()
      .includes(query.trim().toLowerCase()),
  );
  const version = JSON.stringify(scope.map((d) => [d.id, d.revision]));
  const visible =
    enabled && !archived && query.trim()
      ? hits.filter((h) => scope.some((d) => d.id === h.doc && d.allowed))
      : [];
  useEffect(() => {
    set([]);
    if (!query.trim() || archived || !enabled) return;
    let mounted = true;
    call<Hit[]>("search", query).then((v) => {
      if (mounted) set(v);
    });
    return () => {
      mounted = false;
    };
  }, [query, version, archived, enabled]);
  return (
    <>
      <div className="line entry">
        <Search />
        <input
          className="grow"
          placeholder="查找文档内容"
          value={query}
          onChange={(e) => search(e.target.value)}
        />
        <button
          className="primary"
          onClick={async () => {
            const files = await call<string[]>("files");
            if (!files.length) return;
            report(await call<string[]>("import", files));
            archive(false);
            search("");
          }}
        >
          <Plus />
          导入文档
        </button>
      </div>
      <div className="line">
        <button
          className={!archived ? "current" : ""}
          aria-pressed={!archived}
          onClick={() => archive(false)}
        >
          <FileText />
          资料
        </button>
        <button
          className={archived ? "current" : ""}
          aria-pressed={archived}
          onClick={() => archive(true)}
        >
          <Archive />
          已归档
        </button>
        {!enabled && <small>知识检索已停用</small>}
      </div>
      {reports.length > 0 && (
        <div className="line wrap">
          <div role="status" className="grow">
            {reports.map((s, i) => (
              <small key={i}>{s}</small>
            ))}
          </div>
          <button onClick={() => report([])}>关闭</button>
        </div>
      )}
      {shown.map((d) => (
        <DocumentRow key={d.id + ":" + d.revision} doc={d} />
      ))}
      {visible.map((h, i) => (
        <article key={i}>
          <h3>
            {h.name} · 第 {h.part} 段
          </h3>
          {h.body}
        </article>
      ))}
      {!shown.length && !visible.length && (
        <Empty>
          {query ? "没有匹配内容" : archived ? "暂无归档" : "暂无文档"}
        </Empty>
      )}
    </>
  );
}
export function Skills({ state }: { state: State }) {
  const disabled = state.prefs.disabled || [];
  const names: Record<string, string> = {
    remember: "记忆写入",
    knowledge: "知识检索",
    schedule: "创建提醒与自动化",
    files: "文件操作",
    web: "网页浏览",
    mac: "电脑操作",
    mcp: "MCP 服务",
  };
  return (
    <>
      <div className="line">
        <h2 className="grow">本地技能</h2>
        <button title="打开技能目录" onClick={() => call("skills")}>
          <FolderOpen />
        </button>
        <button onClick={() => call("addSkill")}>
          <Plus />
          导入技能
        </button>
      </div>
      {state.skills.map((s) => (
        <div className="row" key={s}>
          {s}
        </div>
      ))}
      <h2>可用工具</h2>
      {Object.keys(state.tools).map((k) => (
        <label className="row" key={k}>
          {names[k]}
          <input
            type="checkbox"
            checked={!disabled.includes(k)}
            onChange={() =>
              call("prefs", {
                disabled: disabled.includes(k)
                  ? disabled.filter((v) => v !== k)
                  : [...disabled, k],
              })
            }
          />
        </label>
      ))}
      <h2>MCP · Streamable HTTP</h2>
      <form
        className="line"
        onSubmit={async (e) => {
          e.preventDefault();
          const form = e.currentTarget;
          await call("server", Object.fromEntries(new FormData(form)));
          form.reset();
        }}
      >
        <input name="name" required placeholder="名称" />
        <input
          className="grow"
          type="url"
          name="url"
          required
          placeholder="服务地址"
        />
        <button>
          <Plus />
          添加
        </button>
      </form>
      {state.server.map((s) => (
        <div key={s.id} className="row">
          <input
            type="checkbox"
            checked={s.enabled}
            onChange={() => call("toggle", s)}
          />
          <span className="grow">
            {s.name}
            <small>{s.url}</small>
          </span>
          <Delete id={s.id} />
        </div>
      ))}
    </>
  );
}
