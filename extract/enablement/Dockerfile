FROM node:22.23.0-bookworm-slim@sha256:d9f850096136edbc402debdd8729579a288aac64574ada0ff4db26b6ae58b0b2 AS syntax-dependencies
WORKDIR /syntax
COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts

FROM node:22.23.0-bookworm-slim@sha256:d9f850096136edbc402debdd8729579a288aac64574ada0ff4db26b6ae58b0b2 AS capture
WORKDIR /opt/plow
COPY --from=syntax-dependencies /syntax/node_modules/web-tree-sitter ./node_modules/web-tree-sitter
COPY --from=syntax-dependencies /syntax/node_modules/@repomix/tree-sitter-wasms/out/tree-sitter-javascript.wasm ./node_modules/@repomix/tree-sitter-wasms/out/tree-sitter-javascript.wasm
COPY platform/enablement/bend/compiler.ts platform/enablement/bend/compiler.ts
COPY --from=syntax-dependencies /syntax/node_modules/tree-sitter-bash/tree-sitter-bash.wasm ./node_modules/tree-sitter-bash/tree-sitter-bash.wasm
COPY extract/shell.ts extract/syntax.ts extract/
COPY extract/harness/codex/*.ts extract/harness/codex/*.bend extract/harness/codex/
COPY extract/harness/codex/source/ extract/harness/codex/source/
COPY extract/harness/codex/results/input.ts extract/harness/codex/results/project.bend extract/harness/codex/results/
COPY extract/harness/wire.ts extract/harness/wire.ts
COPY extract/readers/spool.ts extract/readers/*.bend extract/readers/
COPY extract/readers/t3/read.ts extract/readers/t3/history.ts extract/readers/t3/observations.ts extract/readers/t3/receipts.ts extract/readers/t3/pr-watch.ts extract/readers/t3/
COPY extract/readers/github/evidence.bend extract/readers/github/evidence.bend
COPY extract/readers/t3/policy/*.bend extract/readers/t3/policy/
RUN mkdir /opt/plow/policy && node --input-type=module -e 'import { buildPolicies } from "./platform/enablement/bend/compiler.ts"; await buildPolicies("/opt/plow/policy", [[new URL("./extract/harness/codex/rollout.bend", import.meta.url), "collect.mjs"], [new URL("./extract/harness/codex/receipt.bend", import.meta.url), "codex.mjs"], [new URL("./extract/harness/codex/inspection.bend", import.meta.url), "inspection.mjs"], [new URL("./extract/readers/project.bend", import.meta.url), "t3-run.mjs"], [new URL("./extract/readers/capture.bend", import.meta.url), "capture.mjs"]])'
ENV PLOW_COLLECT_MODULE=/opt/plow/policy/collect.mjs \
    PLOW_CODEX_MODULE=/opt/plow/policy/codex.mjs \
    PLOW_INSPECTION_MODULE=/opt/plow/policy/inspection.mjs \
    PLOW_T3_RUN_MODULE=/opt/plow/policy/t3-run.mjs \
    PLOW_CAPTURE_MODULE=/opt/plow/policy/capture.mjs
