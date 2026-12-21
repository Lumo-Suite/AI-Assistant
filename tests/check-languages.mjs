// Run after pnpm build. Pass --screenshots to refresh the README images.
import { chromium } from "playwright-core";
import { join } from "node:path";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const examples = [
  [
    "en",
    "",
    "Travel",
    "Save trip",
    "Tokyo",
    "Ueno Park",
    "Tokyo National Museum",
    "Sumida River cruise",
  ],
  [
    "zh-CN",
    "_CN",
    "旅行",
    "保存旅行",
    "东京",
    "上野公园",
    "东京国立博物馆",
    "隅田川游船",
  ],
  [
    "ja",
    "_JA",
    "旅行",
    "旅行を保存",
    "東京",
    "上野公園",
    "東京国立博物館",
    "隅田川クルーズ",
  ],
  [
    "es",
    "_ES",
    "Viajes",
    "Guardar viaje",
    "Tokio",
    "Parque de Ueno",
    "Museo Nacional de Tokio",
    "Crucero por el río Sumida",
  ],
];
const browser = await chromium.launch({ channel: "chrome" });
try {
  for (const [language, suffix, title, save, city, ...activities] of examples) {
    const page = await browser.newPage({
      locale: language,
      viewport: { width: 1140, height: 890 },
      deviceScaleFactor: 2,
      colorScheme: "light",
    });
    const errors = [];
    page.on("pageerror", (e) => errors.push(e.message));
    page.setDefaultTimeout(5000);
    await page.route("**/*", (route) => {
      const path = new URL(route.request().url()).pathname;
      return /^\/(index\.html|assets\/[\w.-]+\.(js|css))$/.test(path)
        ? route.fulfill({ path: join("dist", path) })
        : route.abort();
    });
    await page.addInitScript(
      ({ city, activities, language }) => {
        const vacation = [
          {
            id: "sample",
            city,
            hotel:
              { "zh-CN": "上野酒店", ja: "上野ホテル" }[language] ||
              "Hotel Ueno",
            people: 2,
            abroad: true,
            zone: "Asia/Tokyo",
            start: "2027-04-04",
            end: "2027-04-08",
            cancel: "2027-04-01T18:00",
            budget: 180000,
            hotelCost: 86000,
            currency: "JPY",
            activities: activities.map((title, i) => ({
              title,
              day: i === 2 ? "2027-04-06" : "2027-04-05",
              clock: ["09:00", "13:30", "15:00"][i],
              cost: [0, 2000, 3600][i],
            })),
            checks: ["护照有效期", "保险和紧急联系人", "返程凭证和住宿确认"],
          },
        ];
        window.assistant = {
          subscribe: () => () => {},
          async call(action, params) {
            if (action === "state")
              return {
                vacation,
                accounts: [],
                follow: [],
                task: [],
                trip: [],
                chat: [],
                model: [],
                schedule: [],
                memory: [],
                doc: [],
                prefs: {},
                cities: [],
                tools: {},
                skills: [],
                providers: ["Gmail"],
              };
            if (action === "vacation") {
              window.saved = params;
              return params;
            }
            return [];
          },
        };
      },
      { city, activities, language },
    );
    await page.goto("http://desktop.invalid/index.html#main");
    const selector = page.locator("header select");
    assert.equal(await selector.inputValue(), "en");
    await page.locator("nav").getByText("Travel", { exact: true }).click();
    await page.getByLabel("My trips").selectOption("sample");
    const hotel = page.getByPlaceholder("Hotel name");
    await hotel.fill("Hotel Ueno Park");
    await selector.selectOption(language);
    await page.getByRole("button", { name: save, exact: true }).waitFor();
    assert.equal(await page.locator("header strong").innerText(), title);
    assert.equal(await page.locator("html").getAttribute("lang"), language);
    assert.equal(await page.locator(".check-grid :checked").count(), 3);
    await page.getByRole("button", { name: save, exact: true }).click();
    const saved = await page.evaluate(() => window.saved);
    assert.equal(saved.hotel, "Hotel Ueno Park");
    assert.equal(saved.checks[0], "护照有效期");
    await page.reload();
    assert.equal(await selector.inputValue(), language);
    await page.locator(".shortcuts button").first().click();
    const input = page.locator(".composer textarea");
    const template = await input.inputValue();
    assert.equal(await page.locator(".composer .preview").count(), 0);
    await input.fill(template + "demo");
    await page
      .locator(".composer .preview")
      .getByText("demo", { exact: true })
      .waitFor();
    await page.locator("nav").getByText(title, { exact: true }).click();
    await page
      .locator(".content select:visible")
      .first()
      .selectOption("sample");
    await page.mouse.move(0, 0);
    await page.locator(".journey .primary:visible").waitFor();
    assert.ok(
      await page
        .locator(".journey .primary:visible")
        .evaluate((el) => el.getBoundingClientRect().bottom < innerHeight),
    );
    const labels = await page.locator(".check-grid").innerText();
    assert.ok(
      labels.includes(
        {
          en: "Passport validity",
          "zh-CN": "护照有效期",
          ja: "パスポートの有効期限",
          es: "Vigencia del pasaporte",
        }[language],
      ),
    );
    if (language === "en" || language === "es") {
      assert.doesNotMatch(
        (await page.locator("aside, .content").allInnerTexts()).join("\n"),
        /\p{Script=Han}/u,
      );
    }
    const path = "docs/travel-" + language + ".png";
    if (process.argv.includes("--screenshots")) await page.screenshot({ path });
    assert.ok(
      (await readFile("README" + suffix + ".md", "utf8")).includes(
        "](" + path + ")",
      ),
    );
    assert.deepEqual(errors, []);
    await page.close();
    console.log(language, "passed");
  }
} finally {
  await browser.close();
}
