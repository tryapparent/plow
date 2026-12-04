# Dashboard CI image preparation

The [Dashboard workflow](workflows/dashboard.yml) builds Grafana from the
checked-out source using BuildKit. It reads the same layer cache that [Platform
verification](../platform/enablement/verification/images/action.yml) writes on
main. BuildKit resolves the Dockerfile and checks its inputs for each layer.
Changes to Go sources, dependencies, the base image or build instructions
invalidate the affected layers. The Dashboard workflow only reads this cache.

On a cache miss the image build runs from source. If Buildx setup or the image
build fails, the workflow leaves the image override empty and the existing
verifier builds Grafana through Compose. The verifier still starts an isolated
loopback fixture, builds its MCP image and runs the same Viewer, MCP and
synthetic demo checks. The job result depends on the verifier succeeding.

To compare repeat cost, include the builder setup and image build steps in the
Dashboard job time. Their clocks are separate from the verifier step clock.
