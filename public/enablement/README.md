# Public site delivery

The site ships the checked-in HTML for `/` and `/brand/` with their artwork, fonts and licenses. It has no generated page bundle or dependency on the Plow evidence stores. Build and verification use shell for Git, filesystem, Compose and HTTP I/O. Caddy and GitHub Actions consume their native YAML configurations. The machine-readable commands live in [verification.json](verification.json).

The homepage dashboard uses HTML and CSS. Its illustrative values come from the Plow Time & Tokens demo. Keep each time or cost bar proportional to the highest displayed value for that unit and give the timeline a text reading order. The site has no dependency on a Grafana session.

## Package a committed revision

Run from the repository root with Git, Bash and gzip. Use a private job directory for the archive and extracted files.

```sh
work=$(mktemp -d /tmp/apparent-dev-plow-public-XXXXXX)
bash public/enablement/build.sh HEAD > "$work/site.tar.gz"
tar -xzf "$work/site.tar.gz" -C "$work"
```

The build reads only the selected commit. It archives the two pages, the tracked public assets and the deployment definition. It produces the same archive bytes when repeated for the same commit with the same tools. Record the commit and archive SHA-256 with a release.

## Serve the site

Run from the checkout root or the root of the extracted archive. The project directory resolves the page and asset mounts relative to `public/`. Keep the `plow-public` project name and reuse the same site directory when reapplying an existing deployment.

```sh
docker compose --project-directory public -p plow-public \
  -f public/enablement/deploy/compose.yaml up -d --wait
```

The default origin is `http://127.0.0.1:3032`, with the port configurable through `PLOW_SITE_PORT`. The existing Cloudflare Tunnel serves it at `https://plow.tryapparent.com`. Caddy mounts only the pages and assets, read-only. The tunnel credential stays in the existing host configuration. The protected Grafana routes have their [own delivery configuration](../../dashboard/access/README.md).

## Verify

```sh
bash public/enablement/verify.sh HEAD
PLOW_SITE_VERIFY_ORIGIN=https://plow.tryapparent.com bash public/enablement/verify.sh HEAD
```

The first command builds twice, compares the archives, starts the packaged Compose project on an ephemeral loopback port, and checks both pages, every packaged asset and the exclusion of deployment files. It reapplies Compose and checks that the same container still serves the same bytes. It removes the candidate and prints the evidence directory and archive hash. The second command also compares the public HTTPS responses against the selected revision. The [Public site workflow](../../.github/workflows/public.yml) runs the first command on PRs and main pushes affecting the site.
