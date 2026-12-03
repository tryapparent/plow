variable "PLOW_GHA_WORKER_SCOPE" {
  default = ""
}

variable "PLOW_PREPARED_POLICIES" {
  default = ""
}

variable "PLOW_GHA_GRAFANA_CACHE_TO" {
  default = ""
}

target "etl" {
  context = "."
  dockerfile = "platform/runtime/Dockerfile"
  tags = ["plow-ci-etl:local"]
  output = ["type=docker"]
  contexts = PLOW_PREPARED_POLICIES == "" ? {} : { compiled-policies = PLOW_PREPARED_POLICIES }
  cache-from = PLOW_GHA_WORKER_SCOPE == "" ? [] : [
    "type=gha,scope=${PLOW_GHA_WORKER_SCOPE},timeout=30s",
    "type=gha,scope=plow-platform-worker-v1,timeout=30s",
  ]
}

target "grafana" {
  context = "."
  dockerfile = "dashboard/enablement/deploy/grafana.Dockerfile"
  tags = ["plow-ci-grafana:local"]
  output = ["type=docker"]
  cache-from = PLOW_GHA_WORKER_SCOPE == "" ? [] : ["type=gha,scope=plow-platform-grafana-v1,timeout=30s"]
  cache-to = PLOW_GHA_GRAFANA_CACHE_TO == "" ? [] : [PLOW_GHA_GRAFANA_CACHE_TO]
}
