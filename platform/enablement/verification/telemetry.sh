set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../../.."

bash platform/enablement/self-host/verify-github.sh "$@"
bash platform/enablement/self-host/verify-t3.sh "$@"
if [[ ${1:-} != --push ]]; then
  bash platform/enablement/legacy.sh
fi
