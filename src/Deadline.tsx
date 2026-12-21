import { tr } from "./i18n";
import * as Dialog from "@radix-ui/react-dialog";
import { useState } from "react";
import { AlarmClock, Check, Trash2 } from "lucide-react";
import { call, dateText, local, type Entry, type State } from "./api";

export function Deadline({
  item,
  entry,
}: {
  item: State["follow"][number];
  entry?: Entry;
}) {
  const [open, show] = useState(false);
  const [error, warn] = useState("");
  const [busy, wait] = useState(false);
  async function save(time: number | null) {
    wait(true);
    try {
      await call("deadline", { id: item.id, time, originalTime: entry?.time });
      show(false);
    } catch (error) {
      warn(String(error).split("Error: ").at(-1) || tr("无法设置期限"));
    } finally {
      wait(false);
    }
  }
  return (
    <Dialog.Root
      open={open}
      onOpenChange={(v) => {
        warn("");
        show(v);
      }}
    >
      <Dialog.Trigger asChild>
        <button
          title={tr("跟进期限")}
          className={entry && entry.time < Date.now() ? "error" : ""}
        >
          <AlarmClock />
          {entry && dateText(entry.time)}
        </button>
      </Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="overlay" />
        <Dialog.Content className="modal">
          <Dialog.Title>{tr("跟进期限")}</Dialog.Title>
          <Dialog.Description className="prose-text">
            {item.subject}
          </Dialog.Description>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void save(
                Date.parse(
                  String(new FormData(e.currentTarget).get("deadline")),
                ),
              );
            }}
          >
            <input
              aria-label={tr("提醒时间")}
              type="datetime-local"
              name="deadline"
              required
              defaultValue={local(
                new Date(entry?.time || Date.now() + 3600000),
              )}
            />
            {error && (
              <div role="alert" className="error">
                {error}
              </div>
            )}
            <div className="line">
              <span className="grow" />
              {entry && (
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => save(null)}
                >
                  <Trash2 />
                  {tr("取消提醒")}
                </button>
              )}
              <Dialog.Close asChild>
                <button type="button">{tr("返回")}</button>
              </Dialog.Close>
              <button className="primary" disabled={busy}>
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
