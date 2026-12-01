set -euo pipefail

cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
mode=${1:-}
if [[ $mode == --push ]]; then shift; fi
revision=$(git rev-parse --verify --end-of-options "${1:-HEAD}^{commit}")
work=$(mktemp -d /tmp/apparent-dev-plow-public-XXXXXX)
printf 'Public verification for %s\nEvidence directory %s\n' "$revision" "$work"

bash public/enablement/build.sh "$revision" > "$work/site.tar.gz"
bash public/enablement/build.sh "$revision" > "$work/repeated.tar.gz"
cmp "$work/site.tar.gz" "$work/repeated.tar.gz"
sha256sum "$work/site.tar.gz"
if [[ $mode == --push ]]; then exit 0; fi
tar -xzf "$work/site.tar.gz" -C "$work"

site="$work/public"
field_hash=$(sha256sum "$site/assets/field.jpg")
field_version=${field_hash:0:12}
for page in "$site/index.html" "$site/brand/index.html"; do
  if [[ $(<"$page") != *"/assets/field.jpg?v=$field_version\""* ]]; then
    printf 'Expected field image version %s in %s\n' "$field_version" "$page" >&2
    exit 1
  fi
done
landing_hash=$(sha256sum "$site/assets/landing/site.css")
landing_version=${landing_hash:0:12}
if [[ $(<"$site/index.html") != *"/assets/landing/site.css?v=$landing_version\""* ]]; then
  printf 'Expected landing stylesheet version %s in %s\n' "$landing_version" "$site/index.html" >&2
  exit 1
fi
job=${work##*-}
export PLOW_SITE_PORT=0
compose() {
  docker compose --project-directory "$site" -p "plow-public-check-${job,,}" \
    -f "$site/enablement/deploy/compose.yaml" "$@"
}
cleanup() {
  local status=$?
  if (( status != 0 )); then
    compose logs > "$work/compose.log" 2>&1 || true
  fi
  if ! compose down --volumes > "$work/cleanup.log" 2>&1; then
    cat "$work/cleanup.log" >&2
    exit 1
  fi
}
trap cleanup EXIT

compare_route() {
  local origin=$1 route=$2 file=$3 mime=$4 response
  response=$(curl --noproxy 127.0.0.1 -fsS --max-time 15 -o "$work/body" \
    -w '%{http_code} %{content_type}' "$origin$route")
  if [[ $response != "200 $mime" && $response != "200 $mime;"* ]]; then
    printf 'Unexpected response for %s%s (%s)\n' "$origin" "$route" "$response" >&2
    return 1
  fi
  cmp "$file" "$work/body"
  printf 'Matched %s%s (%s)\n' "$origin" "$route" "$response"
}

compare_site() {
  local origin=$1 file mime route
  compare_route "$origin" / "$site/index.html" text/html
  compare_route "$origin" /brand/ "$site/brand/index.html" text/html
  compare_route "$origin" /brand/style.css "$site/brand/style.css" text/css
  for file in "$site/assets/"**/*; do
    [[ -f $file ]] || continue
    case "$file" in
      *.jpg) mime=image/jpeg ;;
      *.css) mime=text/css ;;
      *.png) mime=image/png ;;
      *.txt) mime=text/plain ;;
      *.woff2) mime=font/woff2 ;;
      *) printf 'Unsupported site asset %s\n' "${file##*/}" >&2; return 1 ;;
    esac
    route=${file#"$site"}
    if [[ $route == /assets/field.jpg ]]; then
      route+="?v=$field_version"
    elif [[ $route == /assets/landing/site.css ]]; then
      route+="?v=$landing_version"
    fi
    compare_route "$origin" "$route" "$file" "$mime"
  done
}

shopt -s globstar
compose config --quiet
compose up -d --wait --wait-timeout 60
container=$(compose ps -q plow-public)
endpoint=$(compose port plow-public 8080)
[[ -n $container && $endpoint == 127.0.0.1:* ]]
compare_site "http://$endpoint"
for route in /compose.yaml /brand.md /enablement/deploy/compose.yaml /enablement/verify.sh; do
  status=$(curl --noproxy 127.0.0.1 -sS --max-time 5 -o /dev/null -w '%{http_code}' "http://$endpoint$route")
  if [[ $status != 404 ]]; then
    printf 'Expected 404 for %s, got %s\n' "$route" "$status" >&2
    exit 1
  fi
done

compose up -d --wait --wait-timeout 60
[[ $(compose ps -q plow-public) == "$container" ]]
[[ $(compose port plow-public 8080) == "$endpoint" ]]
compare_site "http://$endpoint"
if [[ -n ${PLOW_SITE_VERIFY_ORIGIN:-} ]]; then
  compare_site "${PLOW_SITE_VERIFY_ORIGIN%/}"
fi
