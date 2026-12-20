import Timer from "@deepseek-ai/cordis-plugin-timer";
import AgentRegistry from "@deepseek-ai/dsh-agent";
import AgentLoop from "@deepseek-ai/dsh-agent-loop";
import Llm, { LlmAdapter } from "@deepseek-ai/dsh-llm";
import * as retry from "@deepseek-ai/dsh-llm-retry";
import SessionStore from "@deepseek-ai/dsh-session-store";
import Title from "@deepseek-ai/dsh-session-title";
import Skills from "@deepseek-ai/dsh-skill";
import * as filesystem from "@deepseek-ai/dsh-skill-filesystem";
import * as skillTool from "@deepseek-ai/dsh-tool-skill";
import Prompt from "@deepseek-ai/dsh-system-prompt";
import Tools, { defineTool } from "@deepseek-ai/dsh-tools";
import { randomUUID } from "node:crypto";
import { createInterface } from "node:readline";

export const name = "assistant";
const settings = JSON.parse(process.env.ASSISTANT_CONFIG);
async function bridge(action, data) {
  const response = await fetch(settings.bridge, {
    method: "POST",
    headers: { authorization: settings.ticket },
    body: JSON.stringify({ action, data }),
  });
  if (!response.ok) throw Error(await response.text());
  return response.text();
}

async function messagesFor(options, ctx) {
  // A resumed DSH session can contain older system messages with revoked excerpts.
  // Supply only the prompt built for this turn at the model boundary.
  const messages = [{ role: "system", content: settings.prompt }];
  for (const msg of options.messages) {
    if (msg.role === "system") continue;
    const parts = [],
      calls = [];
    let reasoning = "";
    for (const block of msg.content) {
      if (block.type === "text") parts.push({ type: "text", text: block.text });
      if (block.type === "reasoning") reasoning += block.text;
      if (block.type === "image") {
        const image = await ctx
          .get("attachments")
          .readImage(block.attachment, options.signal);
        parts.push({
          type: "image_url",
          image_url: {
            url:
              "data:" +
              image.ref.mediaType +
              ";base64," +
              Buffer.from(image.data).toString("base64"),
          },
        });
      }
      if (block.type === "tool-call")
        calls.push({
          id: block.id,
          type: "function",
          function: { name: block.name, arguments: block.arguments },
        });
    }
    messages.push({
      role: msg.role,
      content: parts.some((p) => p.type === "image_url")
        ? parts
        : parts.map((p) => p.text).join("\n"),
      tool_call_id: msg.toolCallId,
      tool_calls: calls.length ? calls : undefined,
      reasoning_content: reasoning || undefined,
    });
  }
  return messages;
}

async function* choices(response) {
  if (response.headers.get("content-type")?.includes("application/json")) {
    const choice = (await response.json()).choices?.[0];
    if (choice) yield choice;
    return;
  }
  const { Readable } = await import("node:stream");
  for await (const line of createInterface({
    input: Readable.fromWeb(response.body),
  })) {
    if (!line.startsWith("data:")) continue;
    const data = line.slice(5).trim();
    if (data === "[DONE]") break;
    if (!data) continue;
    const packet = JSON.parse(data);
    if (packet.error) throw Error("模型服务返回错误");
    if (packet.choices?.[0]) yield packet.choices[0];
  }
}
class Provider extends LlmAdapter {
  constructor(ctx) {
    super();
    this.ctx = ctx;
  }
  providerInfo(id) {
    return { id, name: "AI Assistant" };
  }
  async listModels(provider) {
    return [await this.resolveModel(provider, settings.model)];
  }
  async resolveModel(provider, id) {
    return {
      provider,
      id,
      name: id,
      contextWindow: 65536,
      inputModalities: settings.vision ? ["text", "image"] : ["text"],
    };
  }
  async *stream(options) {
    const tools = options.tools?.map(({ name, description, parameters }) => ({
      type: "function",
      function: { name, description, parameters },
    }));
    const res = await fetch(settings.url + "/chat/completions", {
      method: "POST",
      signal: AbortSignal.any(
        [options.signal, AbortSignal.timeout(240000)].filter(Boolean),
      ),
      headers: {
        "Content-Type": "application/json",
        ...(settings.key ? { Authorization: "Bearer " + settings.key } : {}),
      },
      body: JSON.stringify({
        model: settings.model,
        stream: true,
        messages: await messagesFor(options, this.ctx),
        tools: tools?.length ? tools : undefined,
      }),
    });
    if (!res.ok) throw Error("模型接口请求失败 HTTP " + res.status);
    const calls = new Map();
    let finish,
      received = false;
    for await (const choice of choices(res)) {
      const delta = choice.delta || choice.message || {};
      if (delta.reasoning_content)
        yield {
          type: "reasoning-delta",
          index: 0,
          text: delta.reasoning_content,
        };
      if (delta.content) {
        received = true;
        await bridge("delta", delta.content);
        yield { type: "text-delta", index: 1, text: delta.content };
      }
      for (const [i, part] of (delta.tool_calls || []).entries()) {
        const index = part.index ?? i;
        const call = calls.get(index) || { name: "", args: "" };
        call.id = part.id || call.id;
        call.name += part.function?.name || "";
        call.args += part.function?.arguments || "";
        calls.set(index, call);
      }
      finish = choice.finish_reason || finish;
    }
    if (!finish || (!received && !calls.size))
      throw Error("模型响应不完整，请检查模型和接口");
    for (const [i, call] of calls)
      yield {
        type: "tool-call-delta",
        index: i + 2,
        id: call.id || randomUUID(),
        name: call.name,
        argumentsDelta: call.args || "{}",
      };
    yield {
      type: "finish",
      reason: {
        kind:
          finish === "length"
            ? "max-tokens"
            : calls.size
              ? "tool-calls"
              : "stop",
      },
    };
  }
}
export const capabilities = {
  name: "assistant-tools",
  inject: ["tools", "llm"],
  apply(ctx) {
    ctx.llm.registerAdapter(["assistant-api"], new Provider(ctx));
    for (const [name, description] of Object.entries(settings.tools)) {
      ctx.tools.register(
        defineTool({
          name,
          description,
          host: "independent",
          parameters: {
            input: {
              type: "string",
              required: true,
              description: "JSON object encoded as a string",
            },
          },
          output: {
            schema: {
              type: "object",
              additionalProperties: false,
              properties: { result: { type: "string", required: true } },
            },
            render: (_, value) => [{ type: "text", text: value.result }],
          },
          async execute({ input }) {
            return { result: await bridge(name, JSON.parse(input)) };
          },
          presentCall() {
            return { card: "generic", title: name, kind: "other" };
          },
        }),
      );
    }
  },
};
export function apply(ctx) {
  ctx.plugin(Timer);
  ctx.plugin(Llm);
  ctx.plugin(SessionStore);
  ctx.plugin(Title, {
    fallbackMaxWords: 5,
    fallbackMaxBytes: 40,
    maxTitleBytes: 80,
  });
  ctx.plugin(Prompt, {
    includeHarnessIdentity: false,
    includeRuntimeContext: false,
  });
  ctx.plugin(Tools, {});
  if (!settings.chatOnly) {
    ctx.plugin(Skills, {});
    ctx.plugin(filesystem, {
      dshHome: process.env.DSH_HOME,
      customSkillDirs: [settings.skills],
    });
  }
  ctx.plugin(AgentRegistry);
  ctx.plugin(retry);
  if (!settings.chatOnly) ctx.plugin(skillTool, {});
  ctx.plugin(AgentLoop, { maxParallelToolCalls: 1 });
}
