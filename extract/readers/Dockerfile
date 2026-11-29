FROM node:22.23.0-bookworm-slim@sha256:d9f850096136edbc402debdd8729579a288aac64574ada0ff4db26b6ae58b0b2 AS capture
WORKDIR /opt/plow
COPY platform/enablement/bend/compiler.ts platform/enablement/bend/compiler.ts
COPY extract/readers/fixture.ts extract/readers/codex-input.ts extract/readers/*.bend extract/readers/
COPY extract/readers/t3/read.ts extract/readers/t3/history.ts extract/readers/t3/observations.ts extract/readers/t3/receipts.ts extract/readers/t3/
RUN mkdir /opt/plow/policy && node --input-type=module -e 'import { buildPolicies } from "./platform/enablement/bend/compiler.ts"; await buildPolicies("/opt/plow/policy", [[new URL("./extract/readers/project.bend", import.meta.url), "collect.mjs"], [new URL("./extract/readers/capture.bend", import.meta.url), "capture.mjs"]])'
ENV PLOW_COLLECT_MODULE=/opt/plow/policy/collect.mjs \
    PLOW_CAPTURE_MODULE=/opt/plow/policy/capture.mjs
