# Reapply the verified release's Alloy inputs while retaining its loopback
# receiver address and the Compose-managed spool and positions volume.
refresh_alloy() (
  local id installed current source index port changed
  local -a config=(
    extract/alloy/config.txt extract/alloy/collection-health.txt extract/harness/codex/alloy.txt
  )
  local -a mounts=(
    /etc/alloy/config.alloy /etc/alloy/collection-health.alloy /etc/alloy/codex.alloy
  )
  id=$("$@" ps -q alloy) || return
  [[ -n $id ]] || return 0
  installed=$(docker inspect --type container "$id") || return
  current=$(jq -er --arg target "${mounts[0]}" '
    .[0].Mounts[] | select(.Destination == $target and .Type == "bind") | .Source
  ' <<< "$installed") || return
  if [[ $current == */"${config[0]}" ]] &&
      cmp -s "${current%"${config[0]}"}extract/enablement/deploy/alloy.compose.yaml" extract/enablement/deploy/alloy.compose.yaml; then
    changed=false
    for index in "${!config[@]}"; do
      source=$(jq -er --arg target "${mounts[index]}" '
        .[0].Mounts[] | select(.Destination == $target and .Type == "bind") | .Source
      ' <<< "$installed") || return
      if ! cmp -s "$source" "${config[index]}"; then
        changed=true
        break
      fi
    done
    if [[ $changed == false ]]; then return 0; fi
  fi
  port=$(jq -er '.[0].NetworkSettings.Ports["4318/tcp"] |
    select(length == 1 and .[0].HostIp == "127.0.0.1") | .[0].HostPort | select(test("^[0-9]+$"))' <<< "$installed") || return
  PLOW_TEMPO_ALLOY_PORT="$port" "$@" up -d --no-deps --wait --wait-timeout 120 alloy
)
