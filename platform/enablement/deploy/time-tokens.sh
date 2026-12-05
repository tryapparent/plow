set -euo pipefail

cd "$(dirname -- "${BASH_SOURCE[0]}")/../../.."
: "${PLOW_GRAFANA_SOURCE:?Set the canonical Plow checkout}"
: "${PLOW_LGTM_WORKDIR:?Set the existing Grafana runtime directory}"
[[ ${PLOW_ACCESS_IMAGE:-} =~ ^plow-grafana-greenfield:([a-f0-9]{12})$ ]]
revision=${BASH_REMATCH[1]}

container() {
  docker inspect --type container "$1-$2-1" | jq -ce --arg project "$1" --arg service "$2" '
    .[0] | select(.State.Running and .Config.Labels["com.docker.compose.project"] == $project
       and .Config.Labels["com.docker.compose.service"] == $service)'
}

mount_source() {
  jq -er --arg target "$2" --arg kind "$3" '
    [.Mounts[] | select(.Destination == $target and .Type == $kind)]
    | select(length == 1) | .[0].Source | select(startswith("/"))' <<< "$1"
}

setting() {
  jq -er --arg name "$2=" '
    [.Config.Env[] | select(startswith($name)) | ltrimstr($name)] | select(length == 1) | .[0]' <<< "$1"
}

image_needed() {
  local current installed
  current=$(jq -er .Config.Image <<< "$1")
  [[ $current == "$2:"* ]] || return 2
  shift 2
  installed=${current##*:}
  [[ $installed =~ ^[a-f0-9]{12}$ ]] || return 2
  [[ $installed != "$revision" ]] || return 1
  if git -C "$PLOW_GRAFANA_SOURCE" merge-base --is-ancestor "$installed" "$revision"; then
    if git -C "$PLOW_GRAFANA_SOURCE" diff --quiet "$installed" "$revision" -- "$@"; then
      return 1
    else
      [[ $? == 1 ]] || return 2
    fi
    return 0
  fi
  if git -C "$PLOW_GRAFANA_SOURCE" merge-base --is-ancestor "$revision" "$installed"; then return 1; fi
  return 2
}

build_worker_from_ci() (
  [[ ${DOCKER_DEFAULT_PLATFORM:-linux/amd64} == linux/amd64 ]] || exit 1
  architecture=$(docker info --format '{{.OSType}}/{{.Architecture}}') || exit 1
  [[ $architecture == linux/x86_64 || $architecture == linux/amd64 ]] || exit 1

  policies=$(mktemp -d /tmp/apparent-dev-plow-release-policies-XXXXXX) || exit 1
  trap 'rm -rf -- "$policies"' EXIT
  timeout 30s gh run download "${run##*/}" --repo tryapparent/plow \
    --name "plow-worker-policies-$landed" --dir "$policies" || exit 1

  shopt -s dotglob nullglob
  files=("$policies"/*)
  [[ ${#files[@]} == 5 ]] || exit 1
  for name in transform thread-trace.mjs ci-verifier.mjs thread-metadata.mjs provenance.json; do
    file="$policies/$name"
    [[ -s $file && -f $file && ! -L $file ]] || exit 1
  done
  provenance="$policies/provenance.json"
  jq -e --arg revision "$landed" --arg run "$run" '
    (.predicate.buildDefinition.externalParameters.request.root.request.args
      | .target == "compiled-policies"
      and .["vcs:source"] == "https://github.com/tryapparent/plow"
      and .["vcs:revision"] == $revision) and
    (.predicate.runDetails.builder.id | startswith($run + "/attempts/")) and
    ([.subject[].name] | sort == ["ci-verifier.mjs", "thread-metadata.mjs", "thread-trace.mjs", "transform"]) and
    all(.subject[]; .digest.sha256 | test("^[0-9a-f]{64}$"))' "$provenance" >/dev/null || exit 1
  jq -r '.subject[] | "\(.digest.sha256)  \(.name)"' "$provenance" |
    (cd "$policies" && sha256sum --strict --status --check) || exit 1

  header=$(od -An -v -w20 -N20 -tx1 "$policies/transform") || exit 1
  [[ $header == ' 7f 45 4c 46 02 01 01 '* && $header == *' 3e 00' ]] || exit 1
  chmod 0755 "$policies/transform" || exit 1

  printf 'Building the worker with policies from %s.\n' "$run"
  printf 'services:\n  plow-etl:\n    build:\n      additional_contexts:\n        compiled-policies: %s\n' "$policies" |
    "${etl[@]}" -f - build plow-etl
)

pg=$(container plow-load postgres)
worker=$(container plow-etl-production plow-etl)
live=$(container plow-grafana codex-live)
history=$(container plow-grafana codex-backfill)
PLOW_PG_ADMIN_FILE=$(mount_source "$pg" /run/secrets/plow_pg_admin bind)
PLOW_PG_WRITER_FILE=$(mount_source "$pg" /run/secrets/plow_pg_writer bind)
PLOW_PG_READER_FILE=$(mount_source "$pg" /run/secrets/plow_pg_reader bind)
PLOW_ETL_WRITER_FILE=$(mount_source "$worker" /run/secrets/plow_pg_writer bind)
PLOW_ETL_LOKI_TENANT=$(setting "$worker" PLOW_ETL_LOKI_TENANT)
PLOW_CODEX_SESSIONS=$(mount_source "$live" /input/sessions bind)
PLOW_CODEX_ARCHIVES=$(mount_source "$live" /input/archives bind)
PLOW_CODEX_SCOPE=$(setting "$live" PLOW_CAPTURE_SCOPE)
export PLOW_PG_ADMIN_FILE PLOW_PG_WRITER_FILE PLOW_PG_READER_FILE PLOW_ETL_WRITER_FILE PLOW_ETL_LOKI_TENANT
export PLOW_CODEX_SESSIONS PLOW_CODEX_ARCHIVES PLOW_CODEX_SCOPE
export PLOW_CAPTURE_IMAGE="plow-capture:$revision" PLOW_ETL_IMAGE="plow-etl-production:$revision"
[[ -s $PLOW_PG_ADMIN_FILE && -s $PLOW_PG_WRITER_FILE && -s $PLOW_PG_READER_FILE && -s $PLOW_ETL_WRITER_FILE ]]
[[ $PLOW_CODEX_SCOPE =~ ^[a-zA-Z0-9_-]{1,48}$ && $PLOW_ETL_LOKI_TENANT =~ ^[a-zA-Z0-9_.-]+$ ]]
[[ $(mount_source "$live" /spool bind) == "$PLOW_LGTM_WORKDIR/spool" &&
   $(mount_source "$history" /spool bind) == "$PLOW_LGTM_WORKDIR/spool" &&
   $(mount_source "$history" /input/sessions bind) == "$PLOW_CODEX_SESSIONS" &&
   $(mount_source "$history" /input/archives bind) == "$PLOW_CODEX_ARCHIVES" &&
   $(mount_source "$history" /state volume) == "$(mount_source "$live" /state volume)" &&
   $(setting "$history" PLOW_CAPTURE_SCOPE) == "$PLOW_CODEX_SCOPE" ]]

legacy=(docker compose -p plow-grafana -f platform/legacy/compose.yaml)
export PLOW_ETL_MERGE_TRIGGER_DIR="$PLOW_LGTM_WORKDIR/merge-trigger"
mkdir -p -m 0700 "$PLOW_ETL_MERGE_TRIGGER_DIR"
[[ ! -L "$PLOW_ETL_MERGE_TRIGGER_DIR" &&
   $(stat -c '%u:%a' "$PLOW_ETL_MERGE_TRIGGER_DIR") == "$(id -u):700" ]]
etl=(docker compose -p plow-etl-production -f platform/production.compose.yaml -f platform/runtime/merge-trigger.compose.yaml)
load=(-p plow-load -f load/enablement/deploy/compose.yaml)
codex=()
for lane in live backfill; do
  record=$live
  if [[ $lane == backfill ]]; then record=$history; fi
  if image_needed "$record" plow-capture extract platform/enablement/bend package.json package-lock.json .dockerignore; then
    codex+=("codex-$lane")
  else
    [[ $? == 1 ]]
  fi
done
t3=()
for lane in live backfill; do
  if ! record=$(container plow-grafana "t3-$lane" 2>/dev/null); then continue; fi
  if image_needed "$record" plow-capture extract/readers extract/enablement/Dockerfile platform/enablement/bend package.json package-lock.json .dockerignore; then
    scope=$(setting "$record" PLOW_CAPTURE_SCOPE)
    origin=$(setting "$record" PLOW_T3_ORIGIN)
    token_file=$(mount_source "$record" /run/plow-t3-bearer bind)
    network=$(jq -er .HostConfig.NetworkMode <<< "$record")
    [[ -s $token_file && $(mount_source "$record" /spool bind) == "$PLOW_LGTM_WORKDIR/spool" ]]
    if (( ${#t3[@]} )); then
      [[ $scope == "$PLOW_T3_SCOPE" && $origin == "$PLOW_T3_ORIGIN" &&
         $token_file == "$PLOW_T3_READ_TOKEN_FILE" && $network == "$PLOW_T3_NETWORK_MODE" ]]
    fi
    export PLOW_T3_SCOPE="$scope" PLOW_T3_ORIGIN="$origin" PLOW_T3_READ_TOKEN_FILE="$token_file" PLOW_T3_NETWORK_MODE="$network"
    t3+=("t3-$lane")
  else
    [[ $? == 1 ]]
  fi
done
update_worker=false
if image_needed "$worker" plow-etl-production extract transform load/postgres platform/runtime platform/enablement/bend package.json package-lock.json .dockerignore; then
  update_worker=true
else
  [[ $? == 1 ]]
  PLOW_ETL_IMAGE=$(jq -er .Config.Image <<< "$worker")
fi
github_compose=()
if github=$(container plow-grafana github-collector 2>/dev/null); then
  export PLOW_GITHUB_SOURCE="$PWD"
  export PLOW_GITHUB_COLLECTOR_USER=$(jq -er '.Config.User | select(test("^[0-9]+:[0-9]+$"))' <<< "$github")
  export PLOW_GITHUB_CREDENTIAL_DIR=$(mount_source "$github" /run/secrets bind)
  [[ $(mount_source "$github" /spool bind) == "$PLOW_LGTM_WORKDIR/spool" &&
     $(mount_source "$github" /state/github bind) == "$PLOW_LGTM_WORKDIR/github-state" ]]
  github_settings=(
    PLOW_GITHUB_REPOSITORIES PLOW_GITHUB_ACTIONS_SINCE PLOW_GITHUB_ACTIONS_SINCE_BY_ALIAS
    PLOW_GITHUB_CREDENTIAL_LAYOUT PLOW_GITHUB_MAX_REQUESTS PLOW_GITHUB_MAX_STEPS
    PLOW_GITHUB_WORKFLOW_LOGS PLOW_GITHUB_JOB_NAMES
  )
  for input in "${github_settings[@]}"; do
    value=$(setting "$github" "$input")
    export "$input=$value"
  done
  github_image_inputs=(
    extract/readers/github extract/shell.ts extract/syntax.ts extract/readers/project.bend
    extract/harness/codex/tool.bend transform/native/input.bend transform/runtime
    platform/enablement/bend package.json package-lock.json .dockerignore
  )
  github_revision=$(git -C "$PLOW_GRAFANA_SOURCE" log -1 --format=%H "$revision" -- "${github_image_inputs[@]}")
  export PLOW_GITHUB_IMAGE="plow-github-collector:$github_revision"
  export PLOW_LGTM_RESTART=unless-stopped
  if [[ $(jq -er '.Config.Image' <<< "$github") != "$PLOW_GITHUB_IMAGE" ]]; then
    github_compose=("${legacy[@]}" -f extract/readers/github/enablement/legacy.compose.yaml)
  fi
fi
if [[ ${1:-} == --check ]]; then
  "${legacy[@]}" config --quiet
  "${etl[@]}" config --quiet
  docker compose "${load[@]}" config --quiet
  if (( ${#github_compose[@]} )); then "${github_compose[@]}" config --quiet; fi
  exit
fi
[[ $# == 0 ]]

landed=$(git -C "$PLOW_GRAFANA_SOURCE" rev-parse --verify "$revision^{commit}")
runs=$(gh run list --repo tryapparent/plow --workflow repository-policy.yml --limit 50 \
  --json headSha,headBranch,event,status,conclusion,url)
run=$(jq -er --arg sha "$landed" '[.[] | select(.headSha == $sha and .headBranch == "main"
  and .event == "push" and .status == "completed" and .conclusion == "success")][0].url' <<< "$runs")
[[ $run =~ ^https://github\.com/tryapparent/plow/actions/runs/[0-9]+$ ]]
source platform/enablement/deploy/alloy.sh
"${legacy[@]}" -f dashboard/access/enablement/compose.yaml build grafana-mcp
capture=("${codex[@]}" "${t3[@]}")
if (( ${#capture[@]} )); then "${legacy[@]}" build "${capture[0]}"; fi
if [[ $update_worker == true ]] && ! build_worker_from_ci; then
  printf 'Building the worker policies from source.\n'
  "${etl[@]}" build plow-etl
fi
if (( ${#github_compose[@]} )); then "${github_compose[@]}" build github-collector; fi
bash load/enablement/deploy/migrate.sh --schema-only "${load[@]}"
if (( ${#capture[@]} )); then
  "${legacy[@]}" up -d --no-build --no-deps --wait --wait-timeout 120 "${capture[@]}"
fi
if [[ $update_worker == true ]]; then
  "${etl[@]}" up -d --no-build --no-deps --wait --wait-timeout 120 plow-etl
fi
if (( ${#github_compose[@]} )); then
  "${github_compose[@]}" up -d --no-build --no-deps --wait --wait-timeout 120 github-collector
fi
refresh_alloy "${legacy[@]}"
"${etl[@]}" run --rm --no-deps plow-etl-register
printf 'Prepared Time and Tokens producers and schema for %s (%s).\n' "$landed" "$run"
