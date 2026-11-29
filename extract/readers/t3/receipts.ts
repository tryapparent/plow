import { createHash } from "node:crypto";
import { closeSync, openSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { publish } from "../fixture.ts";

type Pending = { lane: string; lines: string[]; keys: string[] };

function key(line: string) {
  const record = JSON.parse(line);
  delete record.observedMs;
  const canonical = JSON.stringify(record, (_name, value) => {
    if (!value || typeof value !== "object" || Array.isArray(value)) return value;
    return Object.fromEntries(Object.keys(value).sort().map(name => [name, value[name]]));
  });
  return createHash("sha256").update(canonical).digest("hex");
}

export function historyReceipts(path: string, directory: string, scope: string) {
  closeSync(openSync(path, "a", 0o600));
  const db = new DatabaseSync(path);
  db.exec(`PRAGMA busy_timeout = 15000;
    PRAGMA synchronous = FULL;
    CREATE TABLE IF NOT EXISTS receipt (digest TEXT PRIMARY KEY) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS pending (id INTEGER PRIMARY KEY CHECK (id = 1), body TEXT NOT NULL);`);
  const lookup = db.prepare("SELECT 1 FROM receipt WHERE digest = ?");
  const record = db.prepare("INSERT INTO receipt (digest) VALUES (?)");
  const peek = db.prepare("SELECT body FROM pending WHERE id = 1");
  const enqueue = db.prepare("INSERT INTO pending (id, body) VALUES (1, ?)");
  const clear = db.prepare("DELETE FROM pending WHERE id = 1");

  function transaction<T>(work: () => T): T {
    db.exec("BEGIN IMMEDIATE");
    try {
      const result = work();
      db.exec("COMMIT");
      return result;
    } catch (error) {
      db.exec("ROLLBACK");
      throw error;
    }
  }

  function flush() {
    const row = peek.get();
    if (!row) return;
    const pending: Pending = JSON.parse(String(row.body));
    publish(directory, scope + "-" + pending.lane, pending.lines, 128);
    for (const digest of pending.keys) record.run(digest);
    clear.run();
  }

  return {
    stage(lane: string, lines: string[]) {
      const count = transaction(() => {
        flush();
        const fresh = new Map<string, string>();
        for (const line of lines) {
          const digest = key(line);
          if (!fresh.has(digest) && !lookup.get(digest)) fresh.set(digest, line);
        }
        if (fresh.size) enqueue.run(JSON.stringify({ lane, lines: [...fresh.values()], keys: [...fresh.keys()] }));
        return fresh.size;
      });
      if (count) transaction(flush);
      return count;
    },
  };
}
