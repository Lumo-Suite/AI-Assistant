import { useState } from "react";
import { call, local, type Vacation, type State } from "./api";
import { nights, vacationCost } from "../desktop/vacation.mjs";
import { Hotel, Plus, Trash2, Globe, Map, Save } from "lucide-react";

const destinations: Record<string, string> = {
  "东京|大阪|京都|札幌|名古屋|东京羽田|东京成田|NRT|HND|KIX": "Asia/Tokyo",
  "首尔|釜山|ICN": "Asia/Seoul",
  "新加坡|SIN": "Asia/Singapore",
  "香港|HKG": "Asia/Hong_Kong",
  "台北|TPE": "Asia/Taipei",
  "曼谷|普吉|清迈|BKK": "Asia/Bangkok",
  "吉隆坡|KUL": "Asia/Kuala_Lumpur",
  "伦敦|LHR": "Europe/London",
  "巴黎|CDG": "Europe/Paris",
  "罗马|米兰": "Europe/Rome",
  "柏林|法兰克福": "Europe/Berlin",
  "纽约|波士顿|JFK": "America/New_York",
  "洛杉矶|旧金山|西雅图|LAX|SFO": "America/Los_Angeles",
  "悉尼|SYD": "Australia/Sydney",
  "奥克兰|AKL": "Pacific/Auckland",
  "迪拜|DXB": "Asia/Dubai",
  "北京|上海|广州|深圳|杭州|南京|武汉|成都|西安|厦门|重庆|长沙|昆明|苏州|天津|PEK|PVG|SHA|CAN":
    "Asia/Shanghai",
};
export function localZone(city: string, fallback: string) {
  const key = city.trim().toUpperCase().replace(/市$/, "");
  return (
    Object.entries(destinations).find(([places]) =>
      places.split("|").includes(key),
    )?.[1] || fallback
  );
}
const zones = [
  ...new Set([
    Intl.DateTimeFormat().resolvedOptions().timeZone,
    "UTC",
    ...Intl.supportedValuesOf("timeZone"),
  ]),
];
export function Zone({
  value,
  change,
}: {
  value: string;
  change: (zone: string) => void;
}) {
  return (
    <label className="line">
      当地时区
      <select
        className="grow"
        value={value}
        onChange={(e) => change(e.target.value)}
      >
        {zones.map((zone) => (
          <option key={zone}>{zone}</option>
        ))}
      </select>
    </label>
  );
}
const dayAfter = (days: number) => {
  const date = new Date();
  date.setDate(date.getDate() + days);
  return local(date).slice(0, 10);
};
function empty(): Vacation {
  return {
    id: "",
    city: "",
    start: dayAfter(1),
    end: dayAfter(3),
    people: 1,
    zone: zones[0],
    hotel: "",
    cancel: "",
    hotelCost: 0,
    currency: "CNY",
    budget: 0,
    activities: [],
    checks: [],
    abroad: false,
  };
}
const checklist = [
  "护照有效期",
  "签证与过境许可",
  "入境申报与海关要求",
  "保险和紧急联系人",
  "返程凭证和住宿确认",
  "境外支付与通信",
];
export function Vacations({
  state,
  plan,
}: {
  state: State;
  plan: (prompt: string) => void;
}) {
  const [trip, set] = useState(empty);
  const [saved, note] = useState("");
  const patch = (changes: Partial<Vacation>) => {
    set({ ...trip, ...changes });
    note("");
  };
  const total = vacationCost(trip);
  const count = trip.start && trip.end ? nights(trip.start, trip.end) : 0;
  const itinerary = trip.activities
    .map((item, index) => ({ ...item, index }))
    .sort((a, b) => (a.day + a.clock).localeCompare(b.day + b.clock));
  const [busy, wait] = useState(false);
  function edit(
    index: number,
    change: Partial<Vacation["activities"][number]>,
  ) {
    patch({
      activities: trip.activities.map((x, i) =>
        i === index ? { ...x, ...change } : x,
      ),
    });
  }
  return (
    <>
      <div className="line wrap">
        <select
          className="grow"
          aria-label="我的旅行"
          value={trip.id}
          onChange={(e) => {
            set(state.vacation.find((t) => t.id === e.target.value) || empty());
            note("");
          }}
        >
          <option value="">新旅行</option>
          {state.vacation.map((t) => (
            <option key={t.id} value={t.id}>
              {t.city} · {t.start} 至 {t.end}
            </option>
          ))}
        </select>
        <button
          onClick={() => {
            set(empty());
            note("");
          }}
        >
          <Plus />
          新旅行
        </button>
        {trip.id && (
          <button
            title="删除旅行"
            onClick={async () => {
              if (confirm("删除旅行和关联的酒店提醒？")) {
                await call("delete", { id: trip.id });
                set(empty());
                note("");
              }
            }}
          >
            <Trash2 />
          </button>
        )}
      </div>
      <form
        className="journey"
        onSubmit={async (e) => {
          e.preventDefault();
          wait(true);
          try {
            const item = await call<Vacation>("vacation", trip);
            set(item);
            note("旅行已保存");
          } finally {
            wait(false);
          }
        }}
      >
        <div className="line wrap">
          <input
            required
            className="grow"
            placeholder="目的地城市"
            value={trip.city}
            onChange={(e) =>
              patch({
                city: e.target.value,
                zone: localZone(e.target.value, trip.zone),
              })
            }
          />
          <label className="line">
            成人
            <input
              type="number"
              min={1}
              max={30}
              value={trip.people}
              onChange={(e) => patch({ people: +e.target.value })}
            />
          </label>
          <label className="line">
            <input
              type="checkbox"
              checked={trip.abroad}
              onChange={(e) => patch({ abroad: e.target.checked })}
            />
            出境游
          </label>
        </div>
        <Zone value={trip.zone} change={(zone) => patch({ zone })} />
        <div className="line wrap">
          <label>
            入住
            <input
              type="date"
              required
              value={trip.start}
              onChange={(e) => patch({ start: e.target.value })}
            />
          </label>
          <label>
            退房
            <input
              required
              type="date"
              min={trip.start}
              value={trip.end}
              onChange={(e) => patch({ end: e.target.value })}
            />
          </label>
          <small>{count > 0 ? count + " 晚" : "请检查入住日期"}</small>
          <button type="button" onClick={() => call("hotel", trip)}>
            <Hotel />
            Booking.com 查房
          </button>
        </div>
        <div className="line wrap">
          <input
            className="grow"
            placeholder="酒店名称"
            value={trip.hotel}
            onChange={(e) => patch({ hotel: e.target.value })}
          />
          <label>
            免费取消期限
            <input
              type="datetime-local"
              value={trip.cancel}
              onChange={(e) => patch({ cancel: e.target.value })}
            />
          </label>
        </div>
        <div className="line wrap">
          <select
            aria-label="预算币种"
            value={trip.currency}
            onChange={(e) => patch({ currency: e.target.value })}
          >
            {Intl.supportedValuesOf("currency").map((c) => (
              <option key={c}>{c}</option>
            ))}
          </select>
          <label>
            总预算
            <input
              type="number"
              min="0"
              step="0.01"
              value={trip.budget || ""}
              onChange={(e) => patch({ budget: +e.target.value })}
            />
          </label>
          <label>
            住宿总价
            <input
              type="number"
              min="0"
              step="0.01"
              value={trip.hotelCost || ""}
              onChange={(e) => patch({ hotelCost: +e.target.value })}
            />
          </label>
          <small>
            预计 {total.toFixed(2)} {trip.currency}
            {trip.budget > 0 &&
              " · " +
                (trip.budget >= total ? "剩余 " : "超出 ") +
                Math.abs(trip.budget - total).toFixed(2)}
          </small>
        </div>
        <div className="line wrap">
          <h2 className="grow">每日安排</h2>
          <button
            type="button"
            disabled={!trip.city.trim() || count < 1}
            onClick={() =>
              plan(
                "帮我设计" +
                  trip.city +
                  "旅行，" +
                  trip.start +
                  " 至 " +
                  trip.end +
                  "，" +
                  trip.people +
                  " 位成人。预算 " +
                  (trip.budget ? trip.budget + " " + trip.currency : "未定") +
                  "。已安排 " +
                  JSON.stringify(itinerary) +
                  "。按天给出路线、交通耗时、预计支出、预约事项，并标明需要查证的信息。" +
                  (trip.abroad
                    ? "列出需要向官方核实的入境、转机和通信事项。"
                    : ""),
              )
            }
          >
            <Map />
            规划路线
          </button>
          <button
            type="button"
            onClick={() =>
              patch({
                activities: [
                  ...trip.activities,
                  { title: "", day: trip.start, clock: "10:00", cost: 0 },
                ],
              })
            }
          >
            <Plus />
            添加活动
          </button>
        </div>
        {itinerary.map(({ title, day, clock, cost, index }) => (
          <div className="line wrap" key={index}>
            <input
              required
              type="date"
              min={trip.start}
              max={trip.end}
              value={day}
              onChange={(e) => edit(index, { day: e.target.value })}
            />
            <input
              required
              type="time"
              value={clock}
              onChange={(e) => edit(index, { clock: e.target.value })}
            />
            <input
              required
              className="grow"
              placeholder="景点或活动"
              value={title}
              onChange={(e) => edit(index, { title: e.target.value })}
            />
            <input
              type="number"
              aria-label="活动费用"
              min="0"
              step=".01"
              value={cost || ""}
              placeholder="费用"
              onChange={(e) => edit(index, { cost: +e.target.value })}
            />
            <button
              title="移除活动"
              type="button"
              onClick={() =>
                patch({
                  activities: trip.activities.filter((_, i) => i !== index),
                })
              }
            >
              <Trash2 />
            </button>
          </div>
        ))}
        {trip.abroad && (
          <>
            <div className="line">
              <h2 className="grow">
                出境准备 · {trip.checks.length}/{checklist.length}
              </h2>
              <button type="button" onClick={() => call("consular")}>
                <Globe />
                中国领事服务网
              </button>
            </div>
            <div className="check-grid">
              {checklist.map((name) => (
                <label key={name} className="line">
                  <input
                    type="checkbox"
                    checked={trip.checks.includes(name)}
                    onChange={(e) =>
                      patch({
                        checks: e.target.checked
                          ? [...trip.checks, name]
                          : trip.checks.filter((x) => x !== name),
                      })
                    }
                  />
                  {name}
                </label>
              ))}
            </div>
          </>
        )}
        <div className="line">
          <small className="grow" role="status">
            {saved}
          </small>
          <button className="primary" disabled={busy}>
            <Save />
            保存旅行
          </button>
        </div>
      </form>
    </>
  );
}
