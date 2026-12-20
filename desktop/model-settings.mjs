import { randomUUID } from "node:crypto";

export function endpoint(value) {
  const url = new URL(value);
  if (
    url.protocol !== "https:" &&
    !(
      url.protocol === "http:" &&
      ["127.0.0.1", "localhost", "[::1]"].includes(url.hostname)
    )
  )
    throw Error("请输入 HTTPS 或本机地址");
  if (url.username || url.password || url.search || url.hash)
    throw Error("请使用不含凭据和参数的地址");
  return url.href.replace(/\/+$/, "");
}

function details(data, item) {
  if (item && item.kind !== "model") throw Error("模型记录无效");
  const url = endpoint(data.url);
  const model = data.model.trim();
  if (!model) throw Error("请输入模型名称");
  const secret = item?.url === url && !data.clearKey ? item.secret : "";
  return { url, model, secret };
}

export async function testModel(storage, data, item, signal) {
  const { url, model, secret } = details(data, item);
  const key =
    data.key ||
    (secret ? storage.decryptString(Buffer.from(secret, "base64")) : "");
  const timeout = AbortSignal.timeout(30000);
  const result = await fetch(url + "/chat/completions", {
    method: "POST",
    redirect: "error",
    headers: {
      "Content-Type": "application/json",
      ...(key ? { Authorization: "Bearer " + key } : {}),
    },
    body: JSON.stringify({
      model,
      messages: [{ role: "user", content: "Reply OK" }],
      stream: false,
    }),
    signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
  });
  if (!result.ok || !(await result.json()).choices?.length)
    throw Error("连接测试失败 HTTP " + result.status);
  return "连接成功";
}

export function saveModel(db, storage, data, item) {
  const { url, model, secret } = details(data, item);
  if (data.key && !storage.isEncryptionAvailable())
    throw Error("系统钥匙串不可用");
  return db.put("model", {
    id: item?.id || randomUUID(),
    revision: randomUUID(),
    model,
    url,
    secret: data.key
      ? storage.encryptString(data.key).toString("base64")
      : secret,
    vision: data.vision === true,
  });
}
