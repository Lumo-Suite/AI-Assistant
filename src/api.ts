import { locale, tr } from "./i18n";
export type RecordItem = { id: string; kind: string };
export type Entry = RecordItem & {
  text: string;
  time: number;
  repeat: string;
  auto: boolean;
  series?: string;
  source?: string;
  done: boolean;
  enabled: boolean;
};
export type Task = RecordItem & {
  type?: string;
  sessionId: string;
  created: number;
  text: string;
  status: string;
  steps: string[];
  error?: string;
  result?: string;
};
export type Chat = RecordItem & {
  title: string;
  messages: { role: string; text: string; files?: string[] }[];
};
export type Model = {
  id?: string;
  url: string;
  model: string;
  key?: string;
  vision: boolean;
};
export type Memory = RecordItem & {
  text: string;
  category: string;
  pending: boolean;
  conflict?: string;
  source: string;
};
export type Trip = RecordItem & {
  zone?: string;
  source?: string;
  from: string;
  to: string;
  day: string;
  clock: string;
  reference: string;
  lead: number;
  mode: "rail" | "air";
  booked: boolean;
  time: number;
};
export type CalendarEvent = {
  title: string;
  time: number;
  end: number;
  calendar: string;
  place: string;
  allDay: boolean;
};
export type Vacation = {
  id: string;
  version?: number;
  city: string;
  start: string;
  end: string;
  zone: string;
  people: number;
  budget: number;
  currency: string;
  hotel: string;
  hotelCost: number;
  cancel: string;
  abroad: boolean;
  checks: string[];
  activities: { title: string; day: string; clock: string; cost: number }[];
};
export type State = {
  mailAdminOpen: boolean;
  vacation: Vacation[];
  accounts: {
    id: string;
    address: string;
    provider: string;
    host: string;
    revision: string;
  }[];
  providers: string[];
  cities: string[];
  trip: Trip[];
  follow: {
    id: string;
    source: string;
    subject: string;
    sender: string;
    status: string;
    updated: number;
    reminder?: string;
  }[];
  report?: { text: string; time: number };
  login: boolean | null;
  chat: Chat[];
  task: Task[];
  schedule: Entry[];
  model: Model[];
  active: string;
  memory: Memory[];
  doc: (RecordItem & {
    name: string;
    size: number;
    revision?: string;
    category?: string;
    allowed?: boolean;
    archived?: boolean;
  })[];
  server: (RecordItem & { url: string; name: string; enabled: boolean })[];
  prefs: {
    briefTime?: string;
    theme: string;
    rate: number;
    voice: string;
    speak: boolean;
    disabled?: string[];
  };
  tools: Record<string, string>;
  skills: string[];
};
export type Hit = { doc: string; name: string; part: number; body: string };
type Events = { type: string; value: string; id: string };
declare global {
  interface Window {
    assistant: {
      call<T = void>(action: string, data?: unknown): Promise<T>;
      file(file: File): string;
      subscribe(fn: (event: Events) => void): () => void;
    };
  }
}
export const api = window.assistant;
export const call = api.call;
export const dateText = (time: number) =>
  new Date(time).toLocaleString(locale, {
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
export const local = (date: Date) =>
  new Date(+date - date.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
export function remove(id?: string) {
  if (id && confirm(tr("确认删除这条记录？"))) void call("delete", { id });
}
