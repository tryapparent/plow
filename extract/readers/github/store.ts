import { createHash, randomUUID } from "node:crypto";
import { closeSync, existsSync, fsyncSync, linkSync, lstatSync, mkdirSync, openSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

export const digest = (data: string | Buffer) => createHash("sha256").update(data).digest("hex");

export function directory(path: string, privateMode = true) {
  mkdirSync(path, { recursive: true, mode: 0o700 });
  const stat = lstatSync(path);
  if (!stat.isDirectory() || (privateMode && (stat.mode & 0o077))) throw Error("Expected a private GitHub collector directory");
  return path;
}

function syncDirectory(path: string) {
  const fd = openSync(path, "r");
  try { fsyncSync(fd); } finally { closeSync(fd); }
}

export function atomic(path: string, content: string, immutable = false) {
  const root = dirname(path);
  const temporary = join(root, ".staging-" + randomUUID());
  const fd = openSync(temporary, "wx", 0o600);
  try {
    writeFileSync(fd, content);
    fsyncSync(fd);
  } finally {
    closeSync(fd);
  }
  if (!immutable) {
    renameSync(temporary, path);
  } else {
    try { linkSync(temporary, path); }
    catch (error) { if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error; }
    finally { unlinkSync(temporary); }
  }
  syncDirectory(root);
}

export function readState<T>(path: string, initial: () => T): T {
  try { return JSON.parse(readFileSync(path, "utf8")); }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return initial();
    throw Error("GitHub checkpoint is unreadable");
  }
}

export function publishHealth(root: string, scope: string, lines: string[]) {
  atomic(join(root, "github-" + scope + "-" + randomUUID() + ".jsonl"), lines.join("\n") + "\n", true);
}

type Counts = { live: number; backfill: number };
type Batch = { keys: string[]; content: string; totals?: { repositoryKey: string; counts: Counts } };
type EvidenceSpool = { root: string; staged: string; counts: string; outbox: string };

export function evidenceSpool(state: string, root: string) {
  const layout = { root: directory(root), staged: directory(join(state, "staged")),
    counts: directory(join(state, "counts")), outbox: join(state, "outbox.json") };
  flush(layout);
  return layout;
}

function flush(spool: EvidenceSpool) {
  const pending = readState<Batch | null>(spool.outbox, () => null);
  if (!pending) return;
  const filename = digest(pending.keys.join(":")) + ".jsonl";
  atomic(join(spool.root, filename), pending.content, true);
  for (const key of pending.keys) {
    const marker = join(spool.staged, key);
    if (!existsSync(marker)) closeSync(openSync(marker, "wx", 0o600));
  }
  syncDirectory(spool.staged);
  if (pending.totals) {
    atomic(join(spool.counts, pending.totals.repositoryKey), JSON.stringify(pending.totals.counts));
  }
  unlinkSync(spool.outbox);
  syncDirectory(dirname(spool.outbox));
}

export function stagedCounts(spool: EvidenceSpool, repository: string) {
  return readState<Counts>(join(spool.counts, digest(repository)), () => ({ live: 0, backfill: 0 }));
}

export function publishEvidence(spool: EvidenceSpool, repository: string,
  variants: Map<string, { stagingLane: string; render: () => string }>,
  advance: (counts: Counts, lanes: string[]) => Counts) {
  const fresh = [...variants].filter(([key]) => !existsSync(join(spool.staged, key)));
  if (!fresh.length) return;
  const { live, backfill } = advance(stagedCounts(spool, repository), fresh.map(([, variant]) => variant.stagingLane));
  const batch: Batch = { keys: fresh.map(([key]) => key),
    content: fresh.map(([, variant]) => variant.render()).join("\n") + "\n",
    totals: { repositoryKey: digest(repository), counts: { live, backfill } } };
  atomic(spool.outbox, JSON.stringify(batch));
  flush(spool);
}
