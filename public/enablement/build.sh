set -euo pipefail

cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
revision=$(git rev-parse --verify --end-of-options "${1:-HEAD}^{commit}")
git archive --format=tar "$revision" -- \
  public/index.html public/brand/index.html public/assets \
  public/compose.yaml public/enablement/deploy/compose.yaml |
  gzip -n
