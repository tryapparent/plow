for file in "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" "$PLOW_ETL_GRAFANA_PASSWORD_FILE"; do
  openssl rand -hex 24 > "$file"
  chmod 444 "$file"
done
compose up -d --wait --wait-timeout 120 loki tempo postgres
bash load/enablement/deploy/migrate.sh -p "$project" -f platform/compose.yaml
worker_build=(--build)
if [[ ${PLOW_VERIFY_PREPARED_IMAGES:-} == 1 ]]; then
  export PLOW_ETL_IMAGE=plow-ci-etl:local
  export PLOW_ETL_GRAFANA_IMAGE=plow-ci-grafana:local
  worker_build=(--no-build)
fi
compose up -d "${worker_build[@]}" --wait --wait-timeout 120 plow-etl
compose run --rm --no-deps plow-etl-register platform/runtime/register.ts
image_args=(--build)
if [[ -n ${PLOW_GRAFANA_IMAGE:-} || ${PLOW_VERIFY_PREPARED_IMAGES:-} == 1 ]]; then image_args=(--no-build); fi
compose up -d "${image_args[@]}" --wait --wait-timeout 120 grafana-etl
