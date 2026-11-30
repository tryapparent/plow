import { mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const [source, destination, mode] = process.argv.slice(2);
const day = 86_400_000;
const sampleEnd = Date.parse('2025-02-19T00:00:00Z');
const sampleClock = /2025-02-1[2-9]T\d\d:\d\d:\d\dZ/g;
const traceClock = /"@DATE:(2025-02-1[2-9]T\d\d:\d\d:\d\dZ)@"/g;

function materialize(now) {
  const offset = Math.floor(now / day) * day - sampleEnd;
  mkdirSync(destination, { recursive: true });
  for (const name of readdirSync(source)) {
    const dashboard = JSON.parse(readFileSync(join(source, name), 'utf8'));
    for (const panel of dashboard.panels) {
      for (const target of panel.targets ?? []) {
        if (target.csvFixture) {
          target.csvContent = readFileSync(join(source, "..", "fixtures", target.csvFixture), "utf8").trimEnd();
          delete target.csvFixture;
        }
        if (target.csvContent) {
          target.csvContent = target.csvContent.replace(sampleClock, clock => new Date(Date.parse(clock) + offset).toISOString());
        }
        if (target.rawFrameContent) {
          target.rawFrameContent = target.rawFrameContent.replace(traceClock, (_, clock) => String(Date.parse(clock) + offset));
        }
      }
    }

    const output = join(destination, name);
    writeFileSync(output + '.tmp', JSON.stringify(dashboard));
    renameSync(output + '.tmp', output);
  }
}

function refreshAtMidnight() {
  const now = Date.now();
  setTimeout(() => {
    materialize(Date.now());
    refreshAtMidnight();
  }, day - (now % day));
}

if (mode === '--watch') {
  refreshAtMidnight();
} else {
  materialize(Date.now());
}
