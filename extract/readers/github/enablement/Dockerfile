FROM node:22.23.0-bookworm-slim@sha256:d9f850096136edbc402debdd8729579a288aac64574ada0ff4db26b6ae58b0b2
WORKDIR /opt/plow
COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts
COPY extract/shell.ts extract/syntax.ts extract/
COPY extract/readers/project.bend extract/readers/
COPY extract/harness/codex/tool.bend extract/harness/codex/
COPY transform/native/input.bend transform/native/
COPY transform/runtime/classify.bend transform/runtime/json.bend transform/runtime/shell-plan.bend transform/runtime/
COPY platform/enablement/bend/compiler.ts platform/enablement/bend/compiler.ts
RUN node --input-type=module -e 'import { prepareCompiler } from "./platform/enablement/bend/compiler.ts"; await prepareCompiler("/opt/plow")'
COPY extract/readers/github/attempts.ts extract/readers/github/cycle.ts extract/readers/github/http.ts \
     extract/readers/github/inventory.ts extract/readers/github/main.ts extract/readers/github/store.ts \
     extract/readers/github/*.bend extract/readers/github/
COPY extract/readers/github/verifier/*.bend extract/readers/github/verifier/input.ts extract/readers/github/verifier/buildkit.ts extract/readers/github/verifier/
COPY extract/readers/github/logs/archive.ts extract/readers/github/logs/attempt.ts extract/readers/github/logs/*.bend extract/readers/github/logs/workflow.ts extract/readers/github/logs/worker-policy.ts extract/readers/github/logs/
ENV PLOW_BEND_BUNDLE=/opt/plow/compiler
ENTRYPOINT ["flock", "-n", "-F", "/state/writer.lock", "node", "extract/readers/github/main.ts"]
