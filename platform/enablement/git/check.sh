#!/bin/sh
set -eu
root=$(git rev-parse --show-toplevel)
if ! command -v node >/dev/null || [ ! -d "$root/node_modules/web-tree-sitter" ]; then
  printf '%s\n' 'pre-commit: install Node 22.18+ and run npm ci --ignore-scripts.' >&2
  exit 1
fi
cd "$root"
node "$root/platform/enablement/git/check-directory-width.ts" "$@"
node "$root/platform/enablement/git/check-comments.ts" "$@"
exec node "$root/platform/enablement/git/check-bend-paths.ts" "$@"
