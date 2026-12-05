# Publish a bounded record for the reviewed command at this call site. Do not
# print arguments, environment variables, or shell expansions.
plow_verification_command() {
  local key=$1
  shift
  if [[ ${GITHUB_ACTIONS:-} != true ]]; then
    "$@"
    return
  fi
  local start=$EPOCHREALTIME finish status=0
  "$@" || status=$?
  finish=$EPOCHREALTIME
  printf 'PLOW_CI_COMMAND_V1 %s %s %s %d\n' "$key" "$start" "$finish" "$status"
  return "$status"
}
