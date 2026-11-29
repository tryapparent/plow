set -euo pipefail

owner=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
: "${PLOW_RESTATE_VIEWER:?Set the approved Tailscale login}"
: "${PLOW_RESTATE_ADMIN_PORT:?Set the Restate loopback admin port}"
: "${PLOW_RESTATE_TAILNET_PORT:?Set a dedicated Tailscale HTTPS port}"
[[ "$PLOW_RESTATE_VIEWER" =~ ^[a-zA-Z0-9._+@-]+$ ]]
for port in "$PLOW_RESTATE_ADMIN_PORT" "$PLOW_RESTATE_TAILNET_PORT"; do
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && ((port <= 65535)) || exit 2
done
[[ "$PLOW_RESTATE_ADMIN_PORT" != "$PLOW_RESTATE_TAILNET_PORT" ]]
settings="$HOME/.config/plow/restate"
node_name=${PLOW_RESTATE_NODE_NAME:-}
if [[ -f $settings/node-name ]]; then
  saved_node=$(<"$settings/node-name")
  [[ -z $node_name || $node_name == "$saved_node" ]] || exit 2
  node_name=$saved_node
elif [[ -z $node_name ]] && docker volume inspect plow-restate_restate-data >/dev/null 2>&1; then
  printf 'Set PLOW_RESTATE_NODE_NAME to the identity recorded in the existing Restate journal\n' >&2
  exit 2
fi
node_name=${node_name:-plow-restate}
[[ "$node_name" =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$ ]] || exit 2
socket="${XDG_RUNTIME_DIR:?}/plow-restate-tailnet/admin.sock"
target="unix:$socket"
if ! sudo -n tailscale serve status --json | jq -e --arg port "$PLOW_RESTATE_TAILNET_PORT" --arg target "$target" '
  ([.Web // {} | to_entries[] | select(.key | endswith(":" + $port)) | .value.Handlers[].Proxy] | all(. == $target)) and
  ([.AllowFunnel // {} | to_entries[] | select(.key | endswith(":" + $port)) | .value] | all(. == false))
' >/dev/null; then
  printf 'Requested Tailscale port is already assigned or cannot be inspected\n' >&2
  exit 1
fi

runtime="$HOME/.local/share/plow-restate"
units="$HOME/.config/systemd/user"
install -d -m 700 "$runtime" "$settings" "$units"
install -m 600 "$owner/tailnet.mjs" "$runtime/tailnet.mjs"
install -m 600 "$owner/../../runtime/restate.compose.yaml" "$runtime/restate.compose.yaml"
install -m 644 "$owner/plow-restate-tailnet.service.txt" "$units/plow-restate-tailnet.service"
printf 'PLOW_RESTATE_VIEWER=%s\nPLOW_RESTATE_ADMIN_PORT=%s\n' "$PLOW_RESTATE_VIEWER" "$PLOW_RESTATE_ADMIN_PORT" > "$settings/tailnet.env"
chmod 600 "$settings/tailnet.env"

export PLOW_ETL_ADMIN_PORT="$PLOW_RESTATE_ADMIN_PORT" PLOW_RESTATE_RESTART=unless-stopped PLOW_RESTATE_NODE_NAME="$node_name"
docker compose -p plow-restate -f "$runtime/restate.compose.yaml" up -d --wait
curl -fsS --retry 15 --retry-all-errors --retry-delay 1 --max-time 3 "http://127.0.0.1:$PLOW_RESTATE_ADMIN_PORT/ui/" >/dev/null
printf '%s\n' "$node_name" > "$settings/node-name"
chmod 600 "$settings/node-name"
systemctl --user daemon-reload
systemctl --user enable plow-restate-tailnet.service
systemctl --user restart plow-restate-tailnet.service
curl -fsS --retry 10 --retry-all-errors --retry-delay 1 --max-time 3 \
  --unix-socket "$socket" -H "Tailscale-User-Login: $PLOW_RESTATE_VIEWER" http://localhost/ui/ >/dev/null
sudo -n tailscale serve --bg --https="$PLOW_RESTATE_TAILNET_PORT" "$target"
