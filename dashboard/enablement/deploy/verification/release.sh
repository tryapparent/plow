set -euo pipefail

owner=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
job=$(mktemp -d /tmp/apparent-dev-dashboard-release-XXXXXX)
trap 'rm -rf -- "$job"' EXIT
export PLOW_LGTM_WORKDIR="$job/runtime" PLOW_GRAFANA_SOURCE="$job/source"
export FIXTURE_GIT="$(command -v git)" FIXTURE_CALLS="$job/calls"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -m 700 "$PLOW_LGTM_WORKDIR" "$job/bin"

git init -q -b main "$PLOW_GRAFANA_SOURCE"
commit() {
  git -C "$PLOW_GRAFANA_SOURCE" -c user.name=Fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false commit -q --allow-empty -m "$1"
  git -C "$PLOW_GRAFANA_SOURCE" rev-parse HEAD
}
OLDER=$(commit older)
ELIGIBLE=$(commit eligible)
SKIPPED=$(commit skipped)
git -C "$PLOW_GRAFANA_SOURCE" update-ref refs/remotes/origin/main "$SKIPPED"
git -C "$PLOW_GRAFANA_SOURCE" remote add origin https://github.com/tryapparent/plow.git
UNLANDED=$(commit unlanded)
export OLDER ELIGIBLE SKIPPED UNLANDED

cat >"$job/bin/git" <<'SHIM'
#!/usr/bin/env bash
set -eu
if [[ $* == "-C $PLOW_GRAFANA_SOURCE fetch --quiet origin refs/heads/main:refs/remotes/origin/main" ]]; then
  exit 0
fi
exec "$FIXTURE_GIT" "$@"
SHIM
cat >"$job/bin/gh" <<'SHIM'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  'run list --repo tryapparent/plow --workflow repository-policy.yml --limit 50 --json databaseId,headSha,headBranch,event,status,conclusion --jq '*)
    jq -n '
      def run($id; $sha; $event; $conclusion):
        {databaseId:$id,headSha:$sha,headBranch:"main",event:$event,status:"completed",conclusion:$conclusion};
      [run(6; env.SKIPPED; "push"; "failure"), run(5; env.SKIPPED; "pull_request"; "success"),
       run(4; env.UNLANDED; "push"; "success"), run(3; env.SKIPPED; "push"; "success"),
       run(2; env.ELIGIBLE; "push"; "success"), run(1; env.OLDER; "push"; "success")]' | jq "${@: -1}"
    ;;
  'run view '[1-6]' --repo tryapparent/plow --json jobs')
    printf '%s\n' "$3" >>"$FIXTURE_CALLS"
    case "$3" in
      3) printf '%s\n' '{"jobs":[{"name":"dashboard / dashboard","conclusion":"skipped"}]}' ;;
      1|2)
        if [[ $3 == 2 ]]; then
          case "$FIXTURE_CASE" in
            transient)
              if [[ $(grep -c '^2$' "$FIXTURE_CALLS") -lt 3 ]]; then
                printf 'HTTP 502: Server Error\n' >&2
                exit 1
              fi
              ;;
            exhausted) printf 'HTTP 502: Server Error\n' >&2; exit 1 ;;
            permanent) printf 'HTTP 403: API rate limit exceeded\n' >&2; exit 1 ;;
            incomplete) printf '%s\n' '{"jobs":[]}'; exit 0 ;;
          esac
        fi
        printf '%s\n' '{"jobs":[{"name":"dashboard / dashboard","conclusion":"success"}]}'
        ;;
      *) exit 99 ;;
    esac
    ;;
  *) exit 99 ;;
esac
SHIM
chmod +x "$job/bin/git" "$job/bin/gh"
export PATH="$job/bin:$PATH"

check() {
  local scenario=$1 expected_status=$2 expected_calls=$3 expected_diagnostic=${4:-}
  local actual_status=0
  : >"$FIXTURE_CALLS"
  FIXTURE_CASE=$scenario bash "$owner/release.sh" --check >"$job/stdout" 2>"$job/stderr" || actual_status=$?
  [[ $actual_status == "$expected_status" && $(<"$FIXTURE_CALLS") == "$expected_calls" ]]
  if [[ $expected_status == 0 ]]; then
    [[ $(<"$job/stdout") == "Dashboard $ELIGIBLE passed https://github.com/tryapparent/plow/actions/runs/2" ]]
  else
    [[ ! -s $job/stdout ]]
  fi
  if [[ -n $expected_diagnostic ]]; then
    grep -Fq "$expected_diagnostic" "$job/stderr"
  fi
  [[ ! -e $PLOW_LGTM_WORKDIR/dashboard-delivered ]]
  [[ -z $(find "$PLOW_LGTM_WORKDIR" -name '.dashboard-jobs-*' -print -quit) ]]
  printf 'Dashboard release check passed for %s.\n' "$scenario"
}

check clean 0 $'3\n2'
check transient 0 $'3\n2\n2\n2' 'Retrying Dashboard jobs for run 2 in 5s.'
check exhausted 1 $'3\n2\n2\n2' 'Could not verify Dashboard jobs for run 2.'
check permanent 1 $'3\n2' 'HTTP 403: API rate limit exceeded'
check incomplete 5 $'3\n2' 'Incomplete Dashboard jobs inventory'
