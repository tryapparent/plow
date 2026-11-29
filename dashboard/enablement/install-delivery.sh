set -euo pipefail
owner=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime="$HOME/.local/share/plow-dashboard-delivery"
units="$HOME/.config/systemd/user"
test -r "$HOME/.config/plow-access/runtime.env"
install -d -m 700 "$runtime" "$units"
install -m 600 "$owner/release.sh" "$runtime/release.sh"
for unit in service timer; do
  install -m 644 "$owner/plow-dashboard-delivery.$unit.txt" "$units/plow-dashboard-delivery.$unit"
done
systemctl --user daemon-reload
systemctl --user enable --now plow-dashboard-delivery.timer
