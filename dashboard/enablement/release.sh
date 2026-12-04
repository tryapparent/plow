set -euo pipefail
umask 077

: "${PLOW_LGTM_WORKDIR:?Set the existing Grafana runtime directory}"
: "${PLOW_GRAFANA_SOURCE:?Set the canonical Plow checkout}"
[[ $(stat -c '%u:%a' "$PLOW_LGTM_WORKDIR") == "$(id -u):700" ]]
[[ $(git -C "$PLOW_GRAFANA_SOURCE" remote get-url origin) =~ ^(git@github\.com:|https://github\.com/)tryapparent/plow(\.git)?$ ]]
case "${1:-}" in
  ""|--check) ;;
  *) exit 2 ;;
esac

# Retry the jobs inventory for the same run so an outage cannot select an older release.
dashboard_jobs() (
  local run=$1 diagnostic delay jobs
  diagnostic=$(mktemp "$PLOW_LGTM_WORKDIR/.dashboard-jobs-XXXXXX") || return
  trap 'rm -f -- "$diagnostic"' EXIT

  for delay in 2 5 0; do
    if jobs=$(timeout --kill-after=5s 30s gh run view "$run" --repo tryapparent/plow --json jobs 2>"$diagnostic"); then
      cat "$diagnostic" >&2
      printf '%s\n' "$jobs"
      return
    fi
    cat "$diagnostic" >&2
    if [[ $delay == 0 ]] || ! grep -Eq '^HTTP (502|503|504):' "$diagnostic"; then
      printf 'Could not verify Dashboard jobs for run %s.\n' "$run" >&2
      return 1
    fi
    printf 'Retrying Dashboard jobs for run %s in %ss.\n' "$run" "$delay" >&2
    sleep "$delay" || return
  done
)

exec 8>"$PLOW_LGTM_WORKDIR/dashboard-delivery.lock"
flock -n 8 || exit 0
git -C "$PLOW_GRAFANA_SOURCE" fetch --quiet origin refs/heads/main:refs/remotes/origin/main
main=$(git -C "$PLOW_GRAFANA_SOURCE" rev-parse refs/remotes/origin/main)
runs=$(gh run list --repo tryapparent/plow --workflow repository-policy.yml --limit 50 \
  --json databaseId,headSha,headBranch,event,status,conclusion \
  --jq '[.[] | select(.headBranch == "main" and .event == "push" and .status == "completed" and .conclusion == "success")]')
revision=
while IFS=$'\t' read -r run candidate; do
  [[ $run =~ ^[0-9]+$ && $candidate =~ ^[0-9a-f]{40}$ ]] || exit 1
  git -C "$PLOW_GRAFANA_SOURCE" merge-base --is-ancestor "$candidate" "$main" || continue
  jobs=$(dashboard_jobs "$run")
  dashboard_passed=$(jq -er '
    if (.jobs | type == "array" and length > 0 and
        all(.[]; (.name | type == "string" and length > 0) and
                 (.conclusion | type == "string" and length > 0))) then
      any(.jobs[]; .name == "dashboard / dashboard" and .conclusion == "success") | tostring
    else error("Incomplete Dashboard jobs inventory")
    end' <<< "$jobs")
  if [[ $dashboard_passed == true ]]; then
    revision=$candidate
    break
  fi
done < <(jq -r '.[] | [.databaseId,.headSha] | @tsv' <<< "$runs")
[[ -n $revision ]] || { printf '%s\n' 'No verified Dashboard release found.'; exit 0; }

image="plow-grafana-greenfield:${revision:0:12}"
printf 'Dashboard %.40s passed https://github.com/tryapparent/plow/actions/runs/%s\n' "$revision" "$run"
[[ ${1:-} != --check ]] || exit 0

: "${PLOW_TAILNET_VIEWER:?Set the existing Tailscale Viewer}"
: "${PLOW_TAILNET_ORIGIN:?Set the existing protected origin}"
[[ $PLOW_TAILNET_ORIGIN =~ ^https://[a-zA-Z0-9.-]+:([0-9]+)$ ]]
export PLOW_TAILNET_HTTPS_PORT="${BASH_REMATCH[1]}"
export PLOW_GRAFANA_PORT=0 PLOW_ACCESS_IMAGE="$image"

current=$(docker inspect --format '{{.Config.Image}}' plow-grafana-grafana-1)
if [[ $current != "$image" ]]; then
  [[ $current =~ ^plow-grafana-greenfield:([0-9a-f]{12})$ ]]
  installed=$(git -C "$PLOW_GRAFANA_SOURCE" rev-parse --verify "${BASH_REMATCH[1]}^{commit}")
  if ! git -C "$PLOW_GRAFANA_SOURCE" merge-base --is-ancestor "$installed" "$revision"; then
    printf 'Protected Grafana already uses a newer or different release %.40s\n' "$installed"
    exit 0
  fi
fi

receipt="$PLOW_LGTM_WORKDIR/dashboard-delivered"
health=$(docker inspect --format '{{.State.Health.Status}}' plow-grafana-grafana-1)

releases="$PLOW_LGTM_WORKDIR/releases"
release="$releases/$revision"
if [[ ! -d $release ]]; then
  mkdir -p "$releases"
  staging=$(mktemp -d "$releases/.dashboard-XXXXXX")
  trap 'rm -rf -- "$staging"' EXIT
  git -C "$PLOW_GRAFANA_SOURCE" archive "$revision" | tar -xp -C "$staging"
  mv -T "$staging" "$release"
  trap - EXIT
fi

recovery="$release/platform/enablement/deploy/recover-dashboard.py"
restored=
if [[ -f $recovery ]]; then
  restored=$(PLOW_LGTM_RESTART=unless-stopped python3 "$recovery" dependencies "$release") || {
    if [[ -n $restored ]]; then printf '%s\n' "$restored"; fi
    exit 1
  }
  if [[ -n $restored ]]; then printf '%s\n' "$restored"; fi
else
  [[ $(docker inspect --format '{{.State.Health.Status}}' plow-load-postgres-1) == healthy ]] || {
    printf '%s\n' 'Load PostgreSQL must be healthy before protected Dashboard deployment.' >&2
    exit 1
  }
fi
if [[ -z $restored && $current == "$image" && $health == healthy && -f $receipt && $(<"$receipt") == "$revision" ]]; then exit 0; fi

if [[ $current != "$image" || $health != healthy ]]; then
  "$HOME/.local/bin/t3-build" -- bash "$release/platform/enablement/deploy/legacy.sh" --access
fi

viewer() {
  curl -fsS --max-time 10 --unix-socket "$PLOW_LGTM_WORKDIR/access-tailnet.sock" \
    -H "X-Forwarded-Host: ${PLOW_TAILNET_ORIGIN#https://}" \
    -H "Tailscale-User-Login: $PLOW_TAILNET_VIEWER" "$@"
}
viewer http://localhost/app/api/user | jq -e '.isGrafanaAdmin == false' >/dev/null
viewer http://localhost/app/api/user/orgs | jq -e 'length == 1 and .[0].role == "Viewer"' >/dev/null
viewer http://localhost/app/api/dashboards/uid/plow-time-tokens |
  jq -e '.meta.provisioned and .dashboard.uid == "plow-time-tokens"' >/dev/null
viewer -H 'Content-Type: application/json' --data-binary \
  '{"from":"now-24h","to":"now","queries":[{"refId":"A","datasource":{"uid":"plow-runtime-postgres","type":"postgres"},"format":"table","rawQuery":true,"rawSql":"SELECT EXISTS (SELECT FROM plow_read.critical_path_summary) AND EXISTS (SELECT FROM plow_read.timeline_publication) AND EXISTS (SELECT FROM plow_read.spend_latest) AND EXISTS (SELECT FROM plow_read.thread_trace_publication) AND EXISTS (SELECT FROM plow_read.pr_cycle_time) AS published"}]}' \
  http://localhost/app/api/ds/query | jq -e '.results.A.status == 200 and .results.A.frames[0].data.values == [[true]]' >/dev/null

temporary=$(mktemp "$receipt.XXXXXX")
trap 'rm -f -- "$temporary"' EXIT
printf '%s\n' "$revision" >"$temporary"
mv -fT "$temporary" "$receipt"
printf 'Delivered Dashboard %.40s and verified the Viewer publication query.\n' "$revision"
