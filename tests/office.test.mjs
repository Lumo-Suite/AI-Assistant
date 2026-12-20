import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { zipSync, strToU8 } from "fflate";
import { openStore, readDocument } from "../desktop/store.mjs";
import { officeText } from "../desktop/office.mjs";

const zip = (files) =>
  Buffer.from(
    zipSync(
      Object.fromEntries(
        Object.entries(files).map(([name, value]) => [name, strToU8(value)]),
      ),
    ),
  );
const rel =
  "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

test("Word extracts visible paragraphs, line breaks and tabs without deleted or hidden runs", async () => {
  const file = zip({
    "word/document.xml":
      '<w:document xmlns:w="urn:word"><w:body><w:p><w:r><w:t>首行</w:t><w:tab/><w:t>A &amp; B</w:t><w:br/><w:t>末行</w:t></w:r><w:r><w:rPr><w:vanish/></w:rPr><w:t>private</w:t></w:r><w:del><w:r><w:t>removed</w:t></w:r></w:del></w:p><w:p><w:r><w:rPr><w:vanish w:val="false"/></w:rPr><w:t>正文</w:t></w:r></w:p></w:body></w:document>',
    "word/comments.xml": "private",
  });
  assert.equal(await officeText(file, ".docx"), "首行\tA & B\n末行\n正文");
});

test("presentation follows the slide list and omits notes, hidden slides, shapes and groups", async () => {
  const file = zip({
    "ppt/presentation.xml":
      '<presentation xmlns:r="' +
      rel +
      '"><sldIdLst><sldId r:id="b"/><sldId r:id="a"/><sldId r:id="c"/></sldIdLst></presentation>',
    "ppt/_rels/presentation.xml.rels":
      '<Relationships><Relationship Id="a" Target="slides/slide1.xml"/><Relationship Id="b" Target="/ppt/slides/slide2.xml"/><Relationship Id="c" Target="slides/slide3.xml"/></Relationships>',
    "ppt/slides/slide1.xml": "<sld><sp><p><r><t>末页</t></r></p></sp></sld>",
    "ppt/slides/slide2.xml":
      '<sld><grpSp><nvGrpSpPr><cNvPr hidden="1"/></nvGrpSpPr><sp><p><r><t>hidden group</t></r></p></sp></grpSp><sp><nvSpPr><cNvPr hidden="true"/></nvSpPr><p><r><t>hidden shape</t></r></p></sp><sp><p><r><t>首页</t></r></p></sp></sld>',
    "ppt/slides/slide3.xml": '<sld show="0"><p><r><t>hidden</t></r></p></sld>',
    "ppt/notesSlides/notesSlide1.xml": "private",
  });
  assert.equal(await officeText(file, ".pptx"), "首页\n\n末页");
});

test("spreadsheet import, protected preview and permitted search exclude hidden content and formula caches", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "office-"));
  const store = openStore(dir, {
    isEncryptionAvailable: () => true,
    encryptString: (t) => Buffer.from(t),
    decryptString: (b) => b.toString(),
  });
  t.after(() => {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const path = join(dir, "test.XLSX");
  writeFileSync(
    path,
    zip({
      "xl/workbook.xml":
        '<workbook xmlns:r="' +
        rel +
        '"><sheets><sheet name="收支" r:id="data"/><sheet name="private" r:id="other" state="veryHidden"/></sheets></workbook>',
      "xl/_rels/workbook.xml.rels":
        '<Relationships><Relationship Id="data" Target="worksheets/sheet1.xml"/><Relationship Id="other" Target="worksheets/sheet2.xml"/></Relationships>',
      "xl/sharedStrings.xml":
        "<sst><si><r><t>东</t></r><r><t>京</t></r><rPh><t>private</t></rPh></si><si><t>private</t></si></sst>",
      "xl/worksheets/sheet1.xml":
        '<worksheet><cols><col min="2" max="2" hidden="1"/></cols><sheetData><row><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="D1"><v>20</v></c></row><row hidden="1"><c t="s"><v>1</v></c></row><row><c t="inlineStr"><is><t>合计</t></is></c><c r="C3"><f>B1</f><v>private</v></c></row></sheetData></worksheet>',
      "xl/worksheets/sheet2.xml":
        "<worksheet><sheetData><row><c><v>private</v></c></row></sheetData></worksheet>",
    }),
  );
  const doc = await store.importFile(path);
  const text = await readDocument(path);
  assert.equal(text, "【收支】\n东京\t\t20\n合计\t[公式]");
  assert.equal(store.preview(doc.id, doc.revision), text);
  assert.deepEqual(store.search("东京"), []);
  store.changeDocument({ ...doc, action: "allow" });
  assert.equal(store.search("东京")[0].body, text);
  assert.deepEqual(store.search("private"), []);
});

test("invalid or empty Office parts cannot produce a partial document", async () => {
  await assert.rejects(
    officeText(
      zip({
        "word/document.xml":
          "<document><body><p><t>" +
          "A".repeat(1000001) +
          "</t></p></body></document>",
      }),
      ".docx",
    ),
    /100 万/,
  );
  await assert.rejects(
    officeText(
      zip({ "word/document.xml": "<document><body/></document>" }),
      ".docx",
    ),
    /正文/,
  );
  await assert.rejects(
    officeText(
      zip({ "word/document.xml": "<!DOCTYPE document><document/>" }),
      ".docx",
    ),
    /声明/,
  );
  await assert.rejects(
    officeText(zip({ "word/other.xml": "<document/>" }), ".docx"),
    /部件/,
  );
});

test("Excel hidden column ranges, sparse rows and zero height defaults", async () => {
  const book = (rows) =>
    zip({
      "xl/workbook.xml":
        '<workbook xmlns:r="' +
        rel +
        '"><sheets><sheet name="sample" r:id="main"/></sheets></workbook>',
      "xl/_rels/workbook.xml.rels":
        '<Relationships><Relationship Id="main" Target="worksheets/sheet.xml"/></Relationships>',
      "xl/worksheets/sheet.xml":
        '<worksheet><sheetFormatPr zeroHeight="1"/><cols><col min="2" max="4" hidden="1"/></cols><sheetData>' +
        rows +
        "</sheetData></worksheet>",
    });
  const sample = book(
    '<row><c><v>hidden</v></c></row><row ht="14"><c r="A2"><v>first</v></c><c r="B2"><v>private</v></c><c r="D2"><v>private</v></c><c r="E2"><v>last</v></c></row>',
  );
  assert.equal(await officeText(sample, ".xlsx"), "【sample】\nfirst\tlast");
  await assert.rejects(
    officeText(
      book(
        Array.from(
          { length: 62 },
          (_, i) =>
            '<row ht="14"><c r="XFD' + (i + 1) + '"><v>42</v></c></row>',
        ).join(""),
      ),
      ".xlsx",
    ),
    /工作表过大/,
  );
});
