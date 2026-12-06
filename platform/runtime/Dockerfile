FROM node:22.23.0-bookworm-slim@sha256:d9f850096136edbc402debdd8729579a288aac64574ada0ff4db26b6ae58b0b2 AS build
WORKDIR /opt/plow
COPY package.json package-lock.json ./
RUN apt-get update && apt-get install -y --no-install-recommends clang libc6-dev && rm -rf /var/lib/apt/lists/*
RUN npm ci --ignore-scripts
COPY platform/enablement/bend/compiler.ts platform/enablement/bend/compiler.ts
COPY transform/cli/main.ts transform/cli/wire.ts transform/cli/

FROM build AS trace-inputs
COPY transform/*.bend transform/
COPY transform/runtime/ transform/runtime/
COPY transform/thread-trace/*.bend transform/thread-trace/
COPY transform/thread-trace/projection/*.bend transform/thread-trace/projection/
COPY transform/thread-trace/spend/*.bend transform/thread-trace/spend/

FROM trace-inputs AS native-source
COPY transform/critical-path/ci-waits.bend transform/critical-path/main.bend transform/critical-path/wait-*.bend transform/critical-path/
COPY transform/native/ transform/native/
COPY transform/overview/ transform/overview/
COPY transform/spend/*.bend transform/spend/
COPY transform/spend/report/ transform/spend/report/
COPY transform/spend/retries/ transform/spend/retries/
RUN mkdir policy && NODE_OPTIONS="--max-old-space-size=14336 --max-semi-space-size=64" \
    node transform/cli/main.ts --compile-native-worker-source policy

FROM native-source AS native-source-ready
RUN touch /tmp/native-source-ready

FROM trace-inputs AS thread-trace
COPY transform/critical-path/ transform/critical-path/
COPY transform/overview/activity-input.bend transform/overview/anomalies.bend transform/overview/
COPY transform/overview/delivery-cycle/native-runs.bend transform/overview/delivery-cycle/
COPY transform/spend/attribution.bend transform/spend/codex.bend transform/spend/pricing.bend transform/spend/reconcile.bend transform/spend/report.bend transform/spend/votes.bend transform/spend/
COPY transform/spend/report/*.bend transform/spend/report/
# Order Bend2 compiles by mounting only the stable completion marker, so native C can change without invalidating the trace cache.
RUN --mount=type=bind,from=native-source-ready,source=/tmp/native-source-ready,target=/tmp/native-source-ready \
    mkdir policy && NODE_OPTIONS=--max-old-space-size=10240 node transform/cli/main.ts --compile-thread-trace policy

FROM native-source AS native-transform
RUN node transform/cli/main.ts --link-native policy

FROM build AS ci-verifier
COPY transform/ci-verifier/ transform/ci-verifier/
COPY transform/runtime/json.bend transform/runtime/
RUN mkdir policy && node transform/cli/main.ts --compile-ci-verifier policy

FROM build AS thread-metadata
COPY transform/activity-spans.bend transform/
COPY transform/overview/activity-input.bend transform/overview/lifecycle.bend transform/overview/stock-lifecycle.bend transform/overview/
COPY transform/runtime/json.bend transform/runtime/
RUN mkdir policy && node transform/cli/main.ts --compile-thread-metadata policy

FROM trace-inputs AS merge-trigger
COPY transform/overview/activity-input.bend transform/overview/
COPY transform/overview/delivery-cycle/trigger.bend transform/overview/delivery-cycle/native-dispatch.bend transform/overview/delivery-cycle/native-runs.bend transform/overview/delivery-cycle/
RUN mkdir policy && node transform/cli/main.ts --compile-merge-trigger policy

FROM scratch AS compiled-policies
COPY --from=native-transform /opt/plow/policy/transform /transform
COPY --from=thread-trace /opt/plow/policy/thread-trace.mjs /thread-trace.mjs
COPY --from=ci-verifier /opt/plow/policy/ci-verifier.mjs /ci-verifier.mjs
COPY --from=thread-metadata /opt/plow/policy/thread-metadata.mjs /thread-metadata.mjs

FROM postgres:17-bookworm@sha256:1eff563f6c868b9b433566e9f3cf6e5c79fbd3b95bf70ec7277d376cdbfc50d7
WORKDIR /opt/plow
COPY --from=build /usr/local/bin/node /usr/local/bin/node
COPY --from=build /opt/plow/package.json ./package.json
COPY --from=build /opt/plow/node_modules ./node_modules
COPY --from=compiled-policies --chmod=0755 /transform ./policy/
# Restore readable modules when a release downloads its artifacts with a private umask.
COPY --from=compiled-policies --chmod=0644 /thread-trace.mjs /ci-verifier.mjs /thread-metadata.mjs ./policy/
COPY --from=merge-trigger --chmod=0644 /opt/plow/policy/merge-trigger.mjs ./policy/
COPY transform/cli/main.ts transform/cli/wire.ts ./transform/cli/
COPY extract/handoff.ts extract/loki.ts extract/loki-trace.ts extract/shell.ts extract/syntax.ts ./extract/
COPY extract/loki/reference.ts ./extract/loki/reference.ts
COPY extract/harness/codex/spend/evidence.ts ./extract/harness/codex/spend/evidence.ts
COPY extract/harness/codex/source/dispatch/index.ts ./extract/harness/codex/source/dispatch/index.ts
COPY extract/harness/codex/source/lifecycle/app-server.ts ./extract/harness/codex/source/lifecycle/app-server.ts
COPY extract/readers/cycle.ts ./extract/readers/cycle.ts
COPY extract/readers/github/spend/read.ts ./extract/readers/github/spend/read.ts
COPY extract/readers/github/verifier/read.ts ./extract/readers/github/verifier/read.ts
COPY load/postgres/publish.ts ./load/postgres/publish.ts
COPY platform/runtime/ ./platform/runtime/
ENV PLOW_TRANSFORM_BINARY=/opt/plow/policy/transform \
    PLOW_THREAD_TRACE_MODULE=/opt/plow/policy/thread-trace.mjs \
    PLOW_CI_VERIFIER_MODULE=/opt/plow/policy/ci-verifier.mjs \
    PLOW_THREAD_METADATA_MODULE=/opt/plow/policy/thread-metadata.mjs \
    PLOW_MERGE_TRIGGER_MODULE=/opt/plow/policy/merge-trigger.mjs \
    BENDRTS="--threads 2"
USER postgres
ENTRYPOINT ["node"]
CMD ["platform/runtime/service.ts"]
