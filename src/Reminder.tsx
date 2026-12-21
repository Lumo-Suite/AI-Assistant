import { tr } from "./i18n";
import { useState } from "react";
import { BellPlus, Pencil, Check } from "lucide-react";
import * as Dialog from "@radix-ui/react-dialog";
import { call, local, type Entry } from "./api";

export function Reminder({
  entry,
  text = "",
  source,
  onSaved,
}: {
  entry?: Entry;
  text?: string;
  source?: string;
  onSaved?: (entry: Entry) => void;
}) {
  const [open, setOpen] = useState(false);
  const [error, warn] = useState("");
  const [saving, setSaving] = useState(false);
  const title = entry
    ? entry.auto
      ? "编辑自动化"
      : "编辑提醒"
    : source
      ? "转为待办"
      : "添加提醒";
  async function save(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    setSaving(true);
    try {
      const saved = await call<Entry>("schedule", {
        id: entry?.id,
        auto: entry?.auto || false,
        source,
        originalTime: entry?.time,
        text: data.get("text"),
        repeat: data.get("repeat"),
        time: +new Date(String(data.get("time"))),
      });
      setOpen(false);
      onSaved?.(saved);
    } catch (e) {
      warn(String(e).split("Error: ").at(-1) || tr("保存失败"));
    } finally {
      setSaving(false);
    }
  }
  return (
    <Dialog.Root
      open={open}
      onOpenChange={(v) => {
        warn("");
        setOpen(v);
      }}
    >
      <Dialog.Trigger asChild>
        <button title={tr(title)} aria-label={tr(title)}>
          {entry ? <Pencil /> : <BellPlus />}
          {!entry && title}
        </button>
      </Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="overlay" />
        <Dialog.Content className="modal" aria-describedby={undefined}>
          <Dialog.Title>{tr(title)}</Dialog.Title>
          <form onSubmit={save}>
            <label>
              {tr("内容")}
              <textarea
                className="reminder-text"
                name="text"
                defaultValue={entry?.text || text}
                required
                rows={4}
              />
            </label>
            <div className="line">
              <label className="grow">
                {tr("时间")}
                <input
                  name="time"
                  type="datetime-local"
                  required
                  defaultValue={local(
                    new Date(
                      entry && entry.time > Date.now()
                        ? entry.time
                        : Date.now() + 3600000,
                    ),
                  )}
                />
              </label>
              <label>
                {tr("重复")}
                <select name="repeat" defaultValue={entry?.repeat || "once"}>
                  <option value="once">{tr("单次")}</option>
                  <option value="daily">{tr("每天")}</option>
                  <option value="weekly">{tr("每周")}</option>
                </select>
              </label>
            </div>
            {error && (
              <div className="error" role="alert">
                {error}
              </div>
            )}
            <div className="line">
              <span className="grow" />
              <Dialog.Close asChild>
                <button type="button">{tr("取消")}</button>
              </Dialog.Close>
              <button className="primary" disabled={saving}>
                <Check />
                {tr("保存")}
              </button>
            </div>
          </form>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
