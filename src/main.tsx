import { tr, locale, LanguageSelect, useLanguage } from "./i18n";
import { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import Markdown from "react-markdown";
import {
  Sun,
  Mail,
  Tickets,
  NotebookPen,
  Globe,
  MonitorSmartphone,
  MessageSquare,
  CalendarDays,
  ListChecks,
  Brain,
  Library,
  Blocks,
  Clock3,
  Settings2,
  Paperclip,
  Mic,
  ArrowUp,
  Square,
  AudioLines,
  Volume2,
  X,
  Plus,
  ChevronRight,
  Copy,
  Check,
  BellPlus,
  CalendarClock,
  FileText,
  Orbit,
  SquarePen,
  Trash2,
} from "lucide-react";
import { api, call, remove, type State } from "./api";
import {
  Entries,
  Agenda,
  Skills,
  Library as Documents,
  Tasks,
  Memories,
  Settings,
  ModelEditor,
} from "./panels";
import "./style.css";
import { Remote } from "./Remote";
import { Vacations } from "./Vacation";
import { Inbox } from "./Inbox";
import { Brief, Trips, Week, Meeting } from "./Organizer";
import type { CalendarEvent } from "./api";
import { Deadline } from "./Deadline";
import { Reminder } from "./Reminder";
import { parseReminder } from "../desktop/reminders.mjs";
import { dateText, type Entry } from "./api";

const pages = {
  今日: Sun,
  对话: MessageSquare,
  任务: ListChecks,
  日历: CalendarDays,
  邮件: Mail,
  出行: Tickets,
  旅行: Globe,
  远程工作: MonitorSmartphone,
  会议: NotebookPen,
  记忆: Brain,
  知识库: Library,
  技能: Blocks,
  自动化: Clock3,
  设置: Settings2,
};
type Page = keyof typeof pages;
const compact = location.hash === "#quick";
function fileInfo(path: string) {
  const name = path.split("/").pop()!;
  const image = /\.png$/i.test(path)
    ? "image/png"
    : /\.jpe?g$/i.test(path)
      ? "image/jpeg"
      : /\.webp$/i.test(path)
        ? "image/webp"
        : undefined;
  return { name, path, image };
}
const friendly = (text: string) => text.replace(/^.*Error: /, "");
function App() {
  useLanguage();
  const [ticketInput, setTicketInput] = useState<{
    text: string;
    source: string;
  }>();
  const [mailTarget, showMail] = useState<{ source: string }>();
  const [mailSummary, summarizeMail] = useState("");
  const [eventTime, setEventTime] = useState(0);
  const [events, setEvents] = useState<CalendarEvent[]>();
  function compose(prompt: string) {
    open();
    draft(prompt);
    attach([]);
  }
  const [page, go] = useState<Page>("今日"),
    [state, set] = useState<State>();
  const [id, select] = useState<string>(),
    [text, draft] = useState(""),
    [paths, attach] = useState<string[]>([]);
  const [streams, stream] = useState<Record<string, string>>({});
  const [recording, record] = useState(false),
    [error, warn] = useState("");
  const [notice, inform] = useState("");
  const [targetDate, focusDay] = useState<number>();
  const [now, clock] = useState(new Date());
  const input = useRef<HTMLTextAreaElement>(null),
    bottom = useRef<HTMLDivElement>(null);
  useEffect(() => {
    document.querySelector(".scroll")?.scrollTo(0, 0);
  }, [page]);
  function open(value?: string) {
    select(value);
    go("对话");
    requestAnimationFrame(() => input.current?.focus());
  }
  useEffect(() => {
    const timer = setInterval(() => clock(new Date()), 30000);
    let version = 0;
    const refresh = async () => {
      const token = ++version;
      const next = await call<State>("state", { compact });
      if (token === version) set(next);
    };

    const fail = (e: PromiseRejectionEvent) => warn(friendly(String(e.reason)));
    window.addEventListener("unhandledrejection", fail);
    const off = api.subscribe((e) => {
      if (e.type === "refresh") void refresh();
      if (e.type === "delta")
        stream((s) => ({ ...s, [e.id]: (s[e.id] || "") + e.value }));
      if (e.type === "end") stream((s) => ({ ...s, [e.id]: "" }));
      if (e.type === "error") warn(friendly(e.value));
      if (e.type === "focus") input.current?.focus();
      if (e.type === "record") record(!!e.value);
      if (e.type === "speech") {
        draft((x) => x + e.value);
        if (!compact) go("对话");
        input.current?.focus();
      }
      if (e.type === "agenda") {
        go("今日");
        void refresh();
      }
      if (e.type === "chat") open(e.id);
    });
    void refresh();
    return () => {
      clearInterval(timer);
      off();
      window.removeEventListener("unhandledrejection", fail);
    };
  }, []);
  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => inform(""), 3200);
    return () => clearTimeout(timer);
  }, [notice]);
  const chat = state?.chat.find((c) => c.id === id);
  useEffect(() => {
    bottom.current?.scrollIntoView();
  }, [streams, chat?.messages.length, page, id]);
  const toast = (error || notice) && (
    <div className="toast" role="alert">
      {error || notice}
      <button
        onClick={() => {
          warn("");
          inform("");
        }}
        title={tr("关闭")}
      >
        <X />
      </button>
    </div>
  );
  if (!state) return toast;
  const model = state.model.find((m) => m.id === state.active);
  const busy = state.task.find(
    (t) =>
      t.sessionId === chat?.id &&
      ["执行中", "等待授权", "等待执行"].includes(t.status) &&
      t.sessionId,
  );
  const entries = [...state.schedule].sort((a, b) => a.time - b.time);
  const startOfDay = new Date(now).setHours(0, 0, 0, 0);
  const pending = entries.filter((e) => !e.auto && !e.done);
  const overdue = pending.filter((e) => e.time < startOfDay);
  const today = entries.filter(
    (e) => !e.auto && new Date(e.time).toDateString() === now.toDateString(),
  );
  const upcoming = pending
    .filter((e) => e.time >= startOfDay && !today.includes(e))
    .slice(0, 3);
  const reminder = paths.length ? null : parseReminder(text, +now);
  function saved(e: Entry) {
    inform(tr("已安排") + " " + dateText(e.time) + " · " + e.text.slice(0, 25));
    focusDay(e.time);
  }
  async function send(asChat = false) {
    if (!text.trim() && !paths.length) return;
    if (reminder && !asChat) {
      const record = await call<Entry>("schedule", {
        ...parseReminder(text),
        auto: false,
        source: page === "对话" ? chat?.id : undefined,
      });
      draft("");
      warn("");
      saved(record);
      return;
    }
    if (!model) {
      if (compact) warn(tr("请先在主窗口添加模型"));
      else go("设置");
      return;
    }
    await call("send", {
      text: text.trim() || tr("请分析附件"),
      id: page === "对话" ? chat?.id : undefined,
      attachments: paths.map(fileInfo),
    });
    draft("");
    attach([]);
    warn("");
  }
  const composer = (
    <section
      className="composer"
      onDragOver={(e) => e.preventDefault()}
      onDrop={(e) => {
        e.preventDefault();
        attach([
          ...paths,
          ...Array.from(e.dataTransfer.files).map((f) => api.file(f)),
        ]);
      }}
    >
      {paths.length > 0 && (
        <div className="line wrap">
          {paths.map((path, i) => (
            <button
              key={i}
              onClick={() => attach(paths.filter((_, k) => i !== k))}
            >
              {fileInfo(path).name}
              <X />
            </button>
          ))}
        </div>
      )}
      <textarea
        ref={input}
        rows={2}
        placeholder={recording ? tr("正在听写…") : tr("有什么需要我帮忙的？")}
        value={text}
        onChange={(e) => draft(e.target.value)}
        onPaste={async (e) => {
          const file = e.clipboardData.files[0];
          if (file?.type === "image/png") {
            e.preventDefault();
            const path = await call<string>(
              "image",
              new Uint8Array(await file.arrayBuffer()),
            );
            attach((v) => [...v, path]);
          }
        }}
        onKeyDown={(e) => {
          if (e.key === "Escape" && compact) void call("hideQuick");
          if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) {
            e.preventDefault();
            void send();
          }
        }}
      />
      {reminder && (
        <div className="line preview">
          <BellPlus />
          <strong>{dateText(reminder.time)}</strong>
          <span className="grow">
            {reminder.repeat === "daily"
              ? tr("每天 ·") + " "
              : reminder.repeat === "weekly"
                ? tr("每周 ·") + " "
                : ""}
            {reminder.text}
          </span>
          {model && (
            <button onClick={() => send(true)}>{tr("发给模型")}</button>
          )}
        </div>
      )}
      <div className="line">
        <button
          title={tr("添加附件")}
          onClick={async () =>
            attach([...paths, ...(await call<string[]>("files"))])
          }
        >
          <Paperclip />
        </button>
        {model ? (
          <select
            title={tr("切换模型")}
            value={model.id}
            onChange={(e) => call("prefs", { modelId: e.target.value })}
          >
            {state.model.map((m) => (
              <option key={m.id} value={m.id}>
                {m.model}
              </option>
            ))}
          </select>
        ) : (
          !compact && <ModelEditor />
        )}
        <span className="grow" />
        <button
          className={recording ? "record" : ""}
          title={recording ? tr("结束听写") : tr("语音输入")}
          onClick={() => call("voice")}
        >
          {recording ? <AudioLines /> : <Mic />}
        </button>
        {reminder ? (
          <button className="primary" onClick={() => send()}>
            <BellPlus />
            {tr("创建提醒")}
          </button>
        ) : busy && page === "对话" ? (
          <button
            className="primary"
            title={tr("停止生成")}
            onClick={() => call("cancel", busy)}
          >
            <Square />
          </button>
        ) : (
          <button
            className="primary"
            disabled={!text.trim() && !paths.length}
            title={tr("发送")}
            onClick={() => send()}
          >
            <ArrowUp />
          </button>
        )}
      </div>
    </section>
  );
  if (compact)
    return (
      <div className="quick">
        {composer}
        {toast}
      </div>
    );
  const hour = now.getHours();
  const tasks = state.task.filter((t) => t.type !== "reminder");
  const attention = tasks.filter((t) =>
    ["失败", "已暂停", "等待授权"].includes(t.status),
  );
  const recent = tasks.filter((t) => !attention.includes(t)).slice(0, 4);
  const source = (value: string) => {
    if (value.startsWith("mail/")) {
      go("邮件");
      showMail({ source: value });
      return;
    }
    if (state.chat.some((c) => c.id === value)) open(value);
    else warn(tr("原对话已删除"));
  };
  function prepare(prompt: string) {
    draft(prompt);
    input.current?.focus();
  }

  const nav = (name: Page) => {
    const Icon = pages[name];
    return (
      <button
        key={name}
        className={page === name ? "current" : ""}
        onClick={() => go(name)}
      >
        <Icon />
        {tr(name)}
      </button>
    );
  };
  return (
    <div className="app">
      <aside>
        <div className="drag" />
        <div className="brand line">
          <Orbit /> AI Assistant
        </div>
        <nav>{(Object.keys(pages) as Page[]).slice(0, -1).map(nav)}</nav>
        <div className="history">
          <div className="line">
            <small className="grow">{tr("最近对话")}</small>
            <button title={tr("新对话")} onClick={() => open()}>
              <SquarePen />
            </button>
          </div>
          {state.chat.map((c) => (
            <div className="line historyItem" key={c.id}>
              <button className="grow" onClick={() => open(c.id)}>
                {c.title}
              </button>
              <button title={tr("删除对话")} onClick={() => remove(c.id)}>
                <Trash2 />
              </button>
            </div>
          ))}
        </div>
        <nav>{nav("设置")}</nav>
      </aside>
      <main>
        <header className="line">
          <strong className="grow">
            {page === "对话" ? chat?.title || tr("新对话") : tr(page)}
          </strong>
          <LanguageSelect />
          {page === "对话" && (
            <button title={tr("停止朗读")} onClick={() => call("speak", "")}>
              <Volume2 />
              <Square />
            </button>
          )}
          <button title={tr("新对话")} onClick={() => open()}>
            <SquarePen />
          </button>
        </header>
        <div className="scroll">
          <div className="content">
            {page === "今日" && (
              <>
                <div className="date">
                  {now.toLocaleDateString(locale, {
                    month: "long",
                    day: "numeric",
                    weekday: "long",
                  })}
                </div>
                <h1>
                  {hour < 6
                    ? tr("夜深了")
                    : hour < 12
                      ? tr("早上好")
                      : hour < 18
                        ? tr("下午好")
                        : tr("晚上好")}
                </h1>
                {composer}
                {!text && (
                  <div className="line wrap shortcuts">
                    <button
                      onClick={() =>
                        prepare(
                          tr("明天下午三点提醒我") +
                            (locale === "zh-CN" ? "" : " "),
                        )
                      }
                    >
                      <BellPlus />
                      {tr("快速提醒")}
                    </button>
                    <button
                      onClick={() =>
                        prepare(
                          tr(
                            "请根据今天的日程和逾期事项，为我列出三件优先事项、时间冲突和可行的安排。只使用已有信息。",
                          ),
                        )
                      }
                    >
                      <CalendarClock />
                      {tr("安排今天")}
                    </button>
                    <button
                      onClick={() =>
                        prepare(
                          tr(
                            "请从以下会议内容提取决定和待办，每项标明负责人和截止日期，未提及的标为待确认。",
                          ) + "\n",
                        )
                      }
                    >
                      <FileText />
                      {tr("整理会议")}
                    </button>
                  </div>
                )}
                {state.follow.length > 0 && (
                  <>
                    <div className="section line">
                      <Mail />
                      <h2>
                        {tr("邮件跟进 ·")} {state.follow.length}
                      </h2>
                    </div>
                    {state.follow.map((item) => (
                      <div className="row" key={item.id}>
                        <button
                          className="mail-title grow"
                          onClick={() => source(item.source)}
                        >
                          {item.subject}
                          <small>
                            {tr(item.status)} · {item.sender} ·{" "}
                            {dateText(item.updated)}
                          </small>
                        </button>
                        <Deadline
                          item={item}
                          entry={state.schedule.find(
                            (e) => e.id === item.reminder,
                          )}
                        />
                        <button
                          title={tr("完成跟进")}
                          onClick={() =>
                            call("follow", { source: item.source, status: "" })
                          }
                        >
                          <Check />
                        </button>
                      </div>
                    ))}
                  </>
                )}
                {overdue.length > 0 && (
                  <>
                    <h2 className="error">
                      {tr("逾期未完成 ·")} {overdue.length}
                    </h2>
                    <Entries entries={overdue} open={source} />
                  </>
                )}
                <div className="section line">
                  <CalendarDays />
                  <h2 className="grow">{tr("今日安排")}</h2>
                  <Reminder onSaved={saved} />
                </div>
                <Entries entries={today} open={source} />
                {upcoming.length > 0 && (
                  <>
                    <h2>{tr("接下来")}</h2>
                    <Entries entries={upcoming} open={source} />
                  </>
                )}
                {attention.length > 0 && (
                  <>
                    <h2>
                      {tr("需要处理 ·")} {attention.length}
                    </h2>
                    <Tasks tasks={attention} open={open} />
                  </>
                )}
                <div className="section line">
                  <ListChecks />
                  <h2 className="grow">{tr("最近任务")}</h2>
                  <button title={tr("全部任务")} onClick={() => go("任务")}>
                    <ChevronRight />
                  </button>
                </div>
                <Tasks tasks={recent} open={open} />
                <Brief
                  state={state}
                  mail={mailSummary}
                  events={events}
                  eventTime={eventTime}
                />
              </>
            )}
            {page === "对话" && (
              <>
                {!chat && (
                  <div className="intro">
                    <Orbit />
                    <h1>{tr("新对话")}</h1>
                  </div>
                )}
                {chat?.messages.map((m, i) => (
                  <div key={i} className={"message " + m.role}>
                    {m.files?.map((f, n) => (
                      <small key={n}>{f}</small>
                    ))}
                    <Markdown>{m.text}</Markdown>
                    {m.role === "assistant" && (
                      <div className="line">
                        <button
                          title={tr("朗读")}
                          onClick={() => call("speak", m.text)}
                        >
                          <Volume2 />
                        </button>
                        <button
                          title={tr("复制回复")}
                          onClick={async () => {
                            await navigator.clipboard.writeText(m.text);
                            inform(tr("已复制"));
                          }}
                        >
                          <Copy />
                        </button>
                        <Reminder
                          source={chat.id}
                          text={m.text}
                          onSaved={saved}
                        />
                      </div>
                    )}
                  </div>
                ))}
                {chat &&
                  !busy &&
                  attention.some((t) => t.sessionId === chat.id) && (
                    <Tasks
                      tasks={attention.filter((t) => t.sessionId === chat.id)}
                      open={open}
                    />
                  )}
                {busy && (
                  <div className="message">
                    <small>
                      {tr(busy.status)} · {busy.steps.at(-1)}
                    </small>
                    <Markdown>{streams[busy.sessionId] || ""}</Markdown>
                  </div>
                )}
                <div ref={bottom} />
              </>
            )}
            {page === "任务" && <Tasks tasks={tasks} open={open} />}
            {page === "日历" && (
              <>
                <Week
                  events={events}
                  load={async () => {
                    setEvents(await call<CalendarEvent[]>("events"));
                    setEventTime(Date.now());
                  }}
                />
                <Agenda
                  entries={entries}
                  open={source}
                  initialDate={targetDate}
                />
              </>
            )}
            <div hidden={page !== "邮件"}>
              <Inbox
                state={state}
                prepare={compose}
                target={mailTarget}
                importTrip={(text, source) => {
                  setTicketInput({ text, source });
                  go("出行");
                }}
                summary={summarizeMail}
              />
            </div>
            {page === "远程工作" && <Remote />}
            <div hidden={page !== "旅行"}>
              <Vacations state={state} plan={compose} />
            </div>
            <div hidden={page !== "出行"}>
              <Trips
                state={state}
                input={ticketInput}
                events={events || []}
                source={source}
              />
            </div>
            <div hidden={page !== "会议"}>
              <Meeting prepare={compose} />
            </div>
            {page === "自动化" && <Agenda entries={entries} auto />}
            {page === "知识库" && <Documents state={state} />}
            {page === "记忆" && <Memories state={state} />}
            {page === "技能" && <Skills state={state} />}
            {page === "设置" && <Settings state={state} />}
          </div>
        </div>
        {page === "对话" && <footer>{composer}</footer>}
      </main>
      {toast}
    </div>
  );
}
createRoot(document.getElementById("root")!).render(<App />);
