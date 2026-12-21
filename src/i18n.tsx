import { useSyncExternalStore } from "react";
import { Languages } from "lucide-react";
import { messages } from "./messages";

const languages = {
  en: "English",
  "zh-CN": "简体中文",
  ja: "日本語",
  es: "Español",
};
type Language = keyof typeof languages;
const columns = { en: 0, ja: 1, es: 2 } as const;
const key = "assistant.language";
const initial = document.documentElement.lang;

function readLanguage(): Language {
  try {
    const saved = localStorage.getItem(key);
    if (saved && Object.hasOwn(languages, saved)) return saved as Language;
  } catch {
    // Storage may be disabled in a private browser window.
  }
  return Object.hasOwn(languages, initial) ? (initial as Language) : "en";
}

export let locale = readLanguage();
document.documentElement.lang = locale;
const listeners = new Set<() => void>();
function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}
function change(next: Language) {
  locale = next;
  document.documentElement.lang = next;
  listeners.forEach((listener) => listener());
}
window.addEventListener("storage", (event) => {
  if (event.key === key || event.key === null) change(readLanguage());
});

// Subscribe at the renderer root so changing language preserves drafts and dialogs.
export function useLanguage() {
  return useSyncExternalStore(subscribe, () => locale);
}

export function tr(source: string, values?: Record<string, string | number>) {
  const text =
    locale === "zh-CN" || !Object.hasOwn(messages, source)
      ? source
      : messages[source][columns[locale]];
  return values
    ? text.replace(/\{(\w+)\}/g, (_, name) => String(values[name]))
    : text;
}

export function LanguageSelect() {
  return (
    <label className="language" title={tr("语言")}>
      <Languages size={17} aria-hidden />
      <select
        aria-label={tr("语言")}
        value={locale}
        onChange={(event) => {
          const next = event.target.value as Language;
          change(next);
          try {
            localStorage.setItem(key, next);
          } catch {
            // The current window can still switch languages.
          }
        }}
      >
        {Object.entries(languages).map(([code, name]) => (
          <option value={code} key={code} lang={code}>
            {name}
          </option>
        ))}
      </select>
    </label>
  );
}
