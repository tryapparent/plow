import { once } from "node:events";
import { isAbsolute } from "node:path";
import WebSocket from "ws";

type Reply = { resolve(value: unknown): void; reject(error: Error): void };
type ReadMethod = "initialize" | "thread/loaded/list" | "thread/read" | "thread/turns/list";

export function object(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : {};
}

export class AppServer {
  #socket: WebSocket;
  #pending = new Map<number, Reply>();
  #nextId = 0;

  constructor(path: string) {
    if (!isAbsolute(path) || /[:?#\r\n]/.test(path)) throw Error("Set an absolute Codex App Server Unix socket path");
    this.#socket = new WebSocket("ws+unix:" + path, { maxPayload: 1024 * 1024, perMessageDeflate: false });
    this.#socket.on("error", () => this.#disconnect());
    this.#socket.on("close", () => this.#disconnect());
    this.#socket.on("message", (payload, binary) => {
      if (binary) return this.close();
      let reply: Record<string, unknown>;
      try { reply = object(JSON.parse(payload.toString())); }
      catch { return this.close(); }
      if (typeof reply.id !== "number") return;
      const request = this.#pending.get(reply.id);
      if (!request) return;
      this.#pending.delete(reply.id);
      if (Object.hasOwn(reply, "result")) request.resolve(reply.result);
      else request.reject(Error("Codex App Server request rejected"));
    });
  }

  #disconnect() {
    for (const pending of this.#pending.values()) pending.reject(Error("Codex App Server disconnected"));
    this.#pending.clear();
  }

  async connect(deadline: AbortSignal, clientName = "plow-native-lifecycle") {
    await once(this.#socket, "open", { signal: deadline });
    await this.read("initialize", { clientInfo: { name: clientName, version: "1" } });
    this.#socket.send(JSON.stringify({ method: "initialized" }));
  }

  read(method: ReadMethod, params: Record<string, unknown>): Promise<unknown> {
    return this.#request(method, params);
  }

  resumeThread(threadId: string): Promise<unknown> {
    return this.#request("thread/resume", { threadId, excludeTurns: true });
  }

  startMergeTurn(threadId: string, batchId: string, prompt: string): Promise<unknown> {
    return this.#request("turn/start", { threadId, clientUserMessageId: "plow-merge:" + batchId,
      turnTrigger: "plow-merge-batch", input: [{ type: "text", text: prompt, text_elements: [] }] });
  }

  #request(method: ReadMethod | "thread/resume" | "turn/start", params: Record<string, unknown>): Promise<unknown> {
    return new Promise((resolve, reject) => {
      if (this.#socket.readyState !== WebSocket.OPEN) {
        reject(Error("Codex App Server disconnected"));
        return;
      }
      const id = ++this.#nextId;
      this.#pending.set(id, { resolve, reject });
      this.#socket.send(JSON.stringify({ id, method, params }), error => {
        if (error) this.close();
      });
    });
  }

  close() {
    this.#disconnect();
    this.#socket.terminate();
  }
}
