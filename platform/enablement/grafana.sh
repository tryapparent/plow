set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
npm ci --prefix dashboard/access --ignore-scripts
bash dashboard/access/check.sh
bash dashboard/enablement/thread-trace-proof.sh
