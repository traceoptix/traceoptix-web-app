# Enterprise operations reference

This directory contains the production Docker Compose distribution for TraceOptix. The stack
runs the web app, ingest worker, PostgreSQL, Redis, and RustFS object storage. A one-shot service applies
checksummed database migrations and provisions result partitions before either application
process starts.

Web and ingest use the separate non-DDL database roles `traceoptix_web` and `traceoptix_worker`.
The schema-owner role is `traceoptix_migrate`; the default bucket-scoped storage identity and
managed policy are `traceoptix-runtime`.
Schema ownership belongs to the migration/dedicated-maintenance process; OAuth secrets go only
to web. Before upgrading an existing stack, follow
[credential isolation and rotation](credential-isolation.md)—new secrets and an ownership/grant
provisioning step are required; old volumes are retained.

Fresh installs use database/admin name `traceoptix` and bucket `traceoptix-artifacts`.
For an existing volume, set `POSTGRES_USER`, `POSTGRES_DB` and `BLOB_BUCKET` to its actual
identities before upgrading; changing environment defaults does not rename stored resources.

The three stateful services use named volumes. Web, worker, migration, and Caddy containers are
disposable.

The web container is a runtime service, not a static-file container. TraceOptix renders its UI
with React Server Components, so Node remains responsible for authenticated page renders, Server
Actions, and route handlers after the build completes. Caddy terminates TLS and proxies requests;
it does not replace the web service as it could for a static SPA.

The Compose project name is `traceoptix-enterprise`, set by `name` in `compose.yaml`. Compose-managed
containers, networks and volumes use this project name.

## Files

| File | Purpose |
| --- | --- |
| `compose.yaml` | The installation: every service, with provisioning files and the proxy built in |
| `compose.caddy.yaml` | Optional public HTTPS entry point |
| `Caddyfile` | TLS and reverse-proxy configuration for the HTTPS overlay |
| `.env.example` | Every optional setting, documented |
| `credential-isolation.md` | Least-privilege setup, upgrade, validation and secret rotation |

The database provisioning SQL and the storage init script ship inside the worker image; the
`setup` job copies them where the one-off jobs read them.

## Requirements

- A Linux host with Docker Engine and Docker Compose v2
- At least 2 GB of memory for a small installation, plus upload headroom
- Persistent disk sized for PostgreSQL and retained report/attachment objects
- Two DNS names when using bundled HTTPS: one for TraceOptix and one for object storage
- A Standard bootstrap administrator (see [setup](README.md#first-standard-administrator)), or a Google OAuth client for SSO
- Outbound HTTPS access for OAuth, container/image downloads, and certificate issuance
- Inbound ports 80 and 443 when using Caddy; SSH should be restricted separately

The single-shot ingest endpoint buffers uploads in the web process. Budget roughly seven times
`TRACEOPTIX_UPLOAD_MAX_SINGLE_SHOT_BYTES` per concurrent upload. Large reports should use presigned uploads rather
than raising this limit indefinitely.

## 1. Prepare DNS and Google OAuth

Create two DNS records pointing at the deployment host, for example:

- `traceoptix.example.com` — the application
- `objects.traceoptix.example.com` — presigned object-storage uploads and downloads

If enabling Google SSO, create a Google OAuth web client and register this exact redirect URI:

```text
https://traceoptix.example.com/api/auth/callback/google
```

The origin and callback must match the final `TRACEOPTIX_URL`; a localhost callback or a different
scheme will fail after Google redirects back.

## 2. Create the deployment environment

Run from this deployment directory:

```bash
cp .env.example .env
chmod 600 .env
```

Secrets need no action: the `setup` job generates each one on the first start, stores it in
the `setup` volume (mode 0400, root only) and gives every service a directory holding only what
that service needs (PRD 20 DST-19). A secret set in `.env` wins over the stored one; that is how an
installation from before generated secrets keeps its own, and how one is rotated deliberately.
If the database or storage already holds data and the `setup` volume is empty, setup stops with a
message rather than generate new secrets over it: restore the volume, or put the original values
in `.env`.

For a production server with TLS, configure:

```dotenv
TRACEOPTIX_URL=https://traceoptix.example.com
# Optional with the TLS overlay: stored files are served on TRACEOPTIX_URL itself. Set this only
# to keep using a separate storage hostname.
#S3_PUBLIC_ENDPOINT=https://objects.traceoptix.example.com

TRACEOPTIX_DOMAIN=traceoptix.example.com
TRACEOPTIX_STORAGE_DOMAIN=objects.traceoptix.example.com
ACME_EMAIL=ops@example.com

AUTH_GOOGLE_ID=your-google-client-id
AUTH_GOOGLE_SECRET=your-google-client-secret
AUTH_ALLOWED_DOMAINS=example.com
TRACEOPTIX_SUPER_ADMIN_EMAILS=admin@example.com,backup-admin@example.com

# Caddy is the only public entry point. Keep the direct services on loopback.
TRACEOPTIX_BIND=127.0.0.1
RUSTFS_API_BIND=127.0.0.1
RUSTFS_CONSOLE_BIND=127.0.0.1
```

`AUTH_ALLOWED_DOMAINS` and `TRACEOPTIX_SUPER_ADMIN_EMAILS` accept comma-separated values. List at
least one super-administrator email you control: unset, the first-login account is the only super
administrator. The deprecated singular
`TRACEOPTIX_SUPER_ADMIN_EMAIL` remains a one-address fallback for existing deployments; do not set
both variables. With the domain list empty, Google admits only existing accounts, emails with a
pending organisation invitation and the configured super administrators; anyone else is refused
and takes no seat. List domains to let their users join on first sign-in. A listed domain admits only accounts managed by that domain's Google Workspace;
a personal Google account on a work address is refused. If users have addresses on a secondary
Workspace domain, list the primary domain too.

Secrets supplied in `.env` are embedded in service connection URLs: keep them URL-safe
(`openssl rand -hex 32`). Never commit `.env`, print it in build logs, or paste rendered Compose
output into an issue.

Review the retention and ingest limits before starting. The defaults retain twelve months and
allow a 100 MiB single-shot upload.

## 3. Choose images

### Use prebuilt images

Set `TRACEOPTIX_WEB_IMAGE` and `TRACEOPTIX_WORKER_IMAGE` to the release's images, for example
`docker.io/nityanarayan44/traceoptix-web:0.1.0-rc.3` and `docker.io/nityanarayan44/traceoptix-worker:0.1.0-rc.3`
(public on Docker Hub; no login needed). Pin immutable release tags or digests rather than
`latest`.
For an image-archive delivery, run `docker load` first, use its exact tags, set
`TRACEOPTIX_PULL_POLICY=never`, and skip the explicit `pull` command below.

## 4. Validate the configuration

Prebuilt images with Caddy:

```bash
docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  config --quiet
```

`config --quiet` validates without rendering secrets to the terminal.

Before continuing, confirm that the firewall exposes only the ports operators actually need.
PostgreSQL and Redis are not published by the Compose stack. In a TLS deployment, ports 3000,
9000, and 9001 should remain loopback-only.

## 5. Start the deployment

### Prebuilt images

```bash
docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  pull

docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  up -d
```

Compose performs startup in this order:

1. `setup` generates or reuses the secrets and writes each service's directory (no network);
   PostgreSQL, Redis, and RustFS then start and become healthy.
2. `db-provision` creates dedicated database roles and transfers app schema ownership;
   `rustfs-init` creates the private bucket, a CORS rule for the `TRACEOPTIX_URL` origin and the
   restricted storage identity, then proves that identity's isolation (see credential isolation).
3. `migrate` applies checksummed migrations and provisions result partitions; `db-grants`
   removes runtime write access to the migration ledger.
4. Web and worker start only after database grants, storage provisioning and Redis succeed.
   A separate `maintenance` service owns periodic partition DDL, without storage/OAuth/Redis secrets.
5. Caddy starts after the app and RustFS are healthy, then obtains TLS certificates.

The first image download and first certificate issuance take longer than later starts.

## 6. Verify the deployment

Use the same Compose file set selected above:

```bash
docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  ps

docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  logs migrate rustfs-init web worker caddy

curl -fsS -H "Authorization: Bearer $TRACEOPTIX_HEALTH_TOKEN" https://traceoptix.example.com/api/health/ready
```

Expected state:

- `postgres`, `redis`, `rustfs`, `web` and `worker` are healthy. The worker reports healthy
  while its database heartbeat keeps landing (every 15 seconds); a minute without one turns it
  `unhealthy`, which usually means it has lost PostgreSQL.
- `maintenance` and `caddy` are running. Maintenance has no health check: it does its work every
  six hours and exits non-zero on failure, so a restart loop is the signal.
- `db-provision`, `migrate`, `db-grants` and `rustfs-init` exited successfully with status 0.
- Deep health reports successful database, queue, partition, and blob-store checks.

Then sign in with Standard credentials or Google SSO, create an organisation/project, upload a small report, and confirm the
worker completes ingestion. A shallow health response alone does not prove browser-to-storage
presigned uploads work through the public storage hostname.

The RustFS console is disabled by default. If you enable it (`RUSTFS_CONSOLE_ENABLE=true`), it
stays on `127.0.0.1:9001`; reach it through an SSH tunnel when needed:

```bash
ssh -L 9001:127.0.0.1:9001 operator@traceoptix-host
```

Then open `http://127.0.0.1:9001/rustfs/console/` locally. Do not publish the administration console.

## Running without bundled Caddy

If an existing load balancer or reverse proxy terminates TLS, omit `compose.caddy.yaml` and send
the application hostname to host port 3000. The kit's own proxy behind it serves both the app and
stored files (`/<bucket>/…`), so one hostname is enough.

Set `TRACEOPTIX_URL` to the external HTTPS URL, and keep `TRACEOPTIX_BIND=127.0.0.1` if your proxy
runs on the same host. Your proxy must preserve the original `Host` header, because it is covered
by every S3 signature, and stream large request bodies without applying a lower upload limit than
TraceOptix.

Installations that keep a separate storage hostname (`S3_PUBLIC_ENDPOINT` set to it) proxy that
hostname to host port 9000 instead, with `RUSTFS_API_BIND` set to the interface your proxy uses. RustFS serves
its admin API and console on the S3 port: refuse `/rustfs/admin/*`, `/minio/admin/*` and
`/rustfs/console*` at the public storage hostname, as the bundled `Caddyfile` does. Nothing
outside the deployment needs them, and `rustfs-init` reaches them on the internal network.

Bind ports 3000 and 9000 only to the private interface used by that proxy. Do not expose plaintext
service ports directly to the Internet.

For a localhost-only rehearsal, Caddy may be omitted and the example HTTP URLs/bindings used, but
that is not a production configuration.

## Routine operations

### Logs

```bash
docker compose --env-file .env -f compose.yaml logs --tail=200 web worker
docker compose --env-file .env -f compose.yaml logs -f worker
```

Add the build/Caddy overlays when inspecting services defined by them.

### Restart application processes

```bash
docker compose --env-file .env -f compose.yaml restart web worker
```

Restarting containers does not reapply configuration changes. After editing `.env`, use the
appropriate `up -d` command so Compose recreates affected containers.

### Stop and start

```bash
docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  stop

docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  start
```

When another proxy owns TLS, omit the Caddy overlay.

Do not run `docker compose down -v` unless the explicit goal is to permanently delete all database,
queue, and object-storage volumes.

## Upgrades

Take and verify backups first.

Follow [credential-isolation upgrade steps](credential-isolation.md#upgrade-an-existing-production-stack)
to stop runtime processes, run all provisioning/migration/grant jobs explicitly, audit credentials
and rotate the old shared secrets. Do not assume a previously exited one-shot container has applied
this release's changes.

For a source deployment, update the checkout to the intended release and repeat the source
`up -d --build` command. For prebuilt images, change both image references to the intended release,
then run `pull` followed by `up -d`.

Watch the migration and application logs:

```bash
docker compose --env-file .env -f compose.yaml logs -f migrate web worker
```

The migration container must exit successfully before web or worker can start. If it fails, do not
bypass the dependency or manually mark migrations as applied. Correct the reported configuration,
connectivity, or SQL problem and run `up -d` again.

Applied migrations are ordered, checksummed, and forward-only. Do not edit a migration from an
older release, and do not assume an older application image is compatible after a new migration
has run.

## Moving from a MinIO deployment

Kits before this release ran MinIO, whose images can no longer be pulled. This kit runs RustFS on
a **new** volume, `traceoptix-enterprise_rustfs-data`, and never touches `traceoptix-enterprise_minio-data`, so the old data stays
intact for rollback. Object keys are copied unchanged, so database rows keep pointing at them.
This needs the MinIO image still cached on the host (`docker image ls minio/minio`) and its volume
on disk.

1. **Back up** PostgreSQL and the MinIO volume, and keep the previous kit directory and `.env`.
2. **Stop writers** with the previous kit, so no upload lands in MinIO after the copy:
   `docker compose --env-file .env -f compose.yaml stop web worker maintenance`.
3. **Install this kit** next to the old one and copy over `.env`. Replace `MINIO_ROOT_USER`,
   `MINIO_ROOT_PASSWORD`, `MINIO_*_BIND/PORT` and `MINIO_IMAGE`/`MINIO_MC_IMAGE` with the
   `RUSTFS_*` settings from `.env.example`; give `RUSTFS_ROOT_PASSWORD` a new value. Keep
   `BLOB_BUCKET`, `TRACEOPTIX_S3_ACCESS_KEY_ID` and its secret: `rustfs-init` recreates that
   identity on RustFS.
4. **Stop the old MinIO** from the previous kit directory: `docker compose ... stop minio`.
5. **Start storage only** from the new kit, which provisions RustFS without starting the app:
   `docker compose --env-file .env -f compose.yaml up -d rustfs-init`, then confirm
   `docker compose ... logs rustfs-init` ends with `runtime identity isolation verified`.
6. **Serve the old volume privately** on the deployment network, with no published port:

   ```bash
   docker run -d --name traceoptix-minio-migrate --network traceoptix-enterprise_default \
     -v traceoptix-enterprise_minio-data:/data -e MINIO_ROOT_USER -e MINIO_ROOT_PASSWORD \
     minio/minio:<cached tag> server /data
   ```

   with `MINIO_ROOT_USER`/`MINIO_ROOT_PASSWORD` exported from the **old** `.env`.
7. **Copy** with rclone, authenticating to each side as its root (export the old MinIO root and
   the new `RUSTFS_ROOT_*` first; nothing is written to disk):

   ```bash
   rc() { docker run --rm --network traceoptix-enterprise_default \
     -e RCLONE_CONFIG_OLD_TYPE=s3 -e RCLONE_CONFIG_OLD_PROVIDER=Minio \
     -e RCLONE_CONFIG_OLD_ENDPOINT=http://traceoptix-minio-migrate:9000 \
     -e RCLONE_CONFIG_OLD_ACCESS_KEY_ID="$MINIO_ROOT_USER" \
     -e RCLONE_CONFIG_OLD_SECRET_ACCESS_KEY="$MINIO_ROOT_PASSWORD" \
     -e RCLONE_CONFIG_NEW_TYPE=s3 -e RCLONE_CONFIG_NEW_PROVIDER=Other \
     -e RCLONE_CONFIG_NEW_ENDPOINT=http://rustfs:9000 -e RCLONE_CONFIG_NEW_FORCE_PATH_STYLE=true \
     -e RCLONE_CONFIG_NEW_ACCESS_KEY_ID="$RUSTFS_ROOT_USER" \
     -e RCLONE_CONFIG_NEW_SECRET_ACCESS_KEY="$RUSTFS_ROOT_PASSWORD" \
     rclone/rclone:1.73 "$@"; }
   rc copy old:"$BLOB_BUCKET" new:"$BLOB_BUCKET" --checksum --s3-no-check-bucket
   ```

8. **Verify** before starting the app. Both must agree:

   ```bash
   rc size old:"$BLOB_BUCKET"; rc size new:"$BLOB_BUCKET"   # object count and total bytes
   rc check old:"$BLOB_BUCKET" new:"$BLOB_BUCKET" --download  # byte comparison, 0 differences
   ```

   Use `--download`: a multipart object's ETag is not an MD5, so a hash-only check skips exactly
   the large evidence files. It reads every object once from each side; budget time accordingly.
9. **Start the app**: `docker rm -f traceoptix-minio-migrate`, then the normal `up -d`. Open an
   old run and download its evidence, and upload a new report through both ingest paths.
10. **Keep `traceoptix-enterprise_minio-data`** until the next verified RustFS backup, then remove it with
    `docker volume rm traceoptix-enterprise_minio-data`.

**Rollback** before step 9 finishes: stop the new kit, return to the previous kit directory and
`.env`, and `up -d` there; MinIO's volume was only read. After the app has accepted uploads on
RustFS, a rollback loses those objects unless they are copied back the same way in reverse.

## Rollback

If migrations did not run, restore the previous image tags/source revision and run `up -d` again.

If a new migration was applied, first check whether the previous application release supports the
new schema. When compatibility is not explicitly documented, the safe rollback is to restore the
matching pre-upgrade PostgreSQL and object-storage backups and then start the previous images. Rolling back
only PostgreSQL or only object storage can leave database rows pointing at missing objects.

## Backups and recovery

Back up these durable data sets:

- PostgreSQL — canonical application state and all normalized test history
- RustFS — immutable uploaded reports and attachments
- Redis — queued/in-flight jobs; useful for an exact operational recovery, though uploads can be
  resubmitted when PostgreSQL and object storage are intact
- `.env` — secrets and configuration, stored in a separate encrypted secret backup
- Caddy data — optional; certificates can be reissued, but preserving the volume avoids needless
  issuance during recovery

The fresh-install default named volumes are:

- `traceoptix-enterprise_setup` — the generated secrets. Without it the database and storage
  cannot be opened. Back it up with them, encrypted, like `.env`.
- `traceoptix-enterprise_postgres-data`
- `traceoptix-enterprise_rustfs-data`
- `traceoptix-enterprise_redis-data`
- `traceoptix-enterprise_caddy-data`
- `traceoptix-enterprise_caddy-config`

Names change if the Compose project name is overridden.

Use `pg_dump`/`pg_restore` or a PostgreSQL-aware managed snapshot for the database. Use `rclone sync`
to another S3 target, RustFS replication, or a cold snapshot of the `rustfs-data` volume for objects. A filesystem copy of a live PostgreSQL
volume is not a valid logical backup. If using cold volume snapshots, stop web and worker first and
follow the storage provider's consistency procedure.

PostgreSQL and object storage form the minimum durable recovery pair. Store their backups together with the
application release/image identifiers that created them. Test restoration on another host; the
existence of backup files is not proof that they can be restored.

After a restore:

1. Restore PostgreSQL and object storage from the same recovery point.
2. Restore `.env` securely and select the matching application images.
3. Start the stack and let `migrate` verify/apply the expected schema.
4. Run deep health and submit a small report through the real public endpoints.
5. Re-submit any upload whose queue job was lost when Redis was not restored.

## Database connection capacity

Set `TRACEOPTIX_DB_WEB_CONNECTIONS` (default 10), `TRACEOPTIX_DB_WORKER_CONNECTIONS` (5),
and `TRACEOPTIX_DB_MAINTENANCE_CONNECTIONS` (2) before recreating the affected application services.
Each value includes both raw and ORM pools for one process. Worker totals must be at least three;
web/maintenance totals at least two. Bundle import concurrency is capped to leave a raw working
connection after its session advisory locks. Count replicas, rollout overlap and operator headroom
against the server's available slots. These settings require no PostgreSQL restart.

## Storage, retention, and capacity

`TRACEOPTIX_DISPATCH_RETENTION_DAYS` defaults to 30 days after delivery acknowledgement.
The shared retention mode keeps this cleanup in dry-run by default; enforcement deletes at most
100 delivered records per sweep and only after successful consumption. Receipts and bundle
identities have no TTL. Migration 0049 retires the pre-0038 receipt table after verifying live
receipt parity; pre-0038 binaries are no longer a supported rollback.

`TRACEOPTIX_RETENTION_MODE` defaults to `dry-run`: the runtime worker reports age-retention
candidates and only expires them when explicitly set to `enforce`. Project run/artifact windows
are 365/90 days by default; abandoned portable staging defaults to seven days. Explicit deletions
and completed-ZIP cleanup use a durable database outbox in both modes. Migration 0042 is required;
stop web/workers while applying it. The worker keeps its non-DDL role and existing storage access.
The dedicated maintenance process still has no storage credentials.

`TRACEOPTIX_RETENTION_MONTHS` now controls when **empty** old result partitions may be removed;
populated partitions wait for run retention.

Before enabling enforcement, inspect project settings, dry-run logs and your backup/version policy.
To test recovery, delete a synthetic run while storage is unavailable, verify its durable intent,
restore storage and check both staging and accepted keys disappear. Repeat with a worker restart
between deletion and acknowledgment. Use synthetic data for this drill.

Record deployment-specific RPO and RTO targets with the backup schedule. On a separate restore
host, record backup age, restore start/end, recovered run/result counts and evidence checksums;
compare achieved data loss and recovery time with those targets. Keep application workers stopped
until the matching database/object pair and pending deletion intents have been inspected, then
start in retention dry-run. Do not restore expired evidence into production without reconciling
its retention/deletion history. No measured restore RPO/RTO is claimed by source tests.

Monitor:

- PostgreSQL and RustFS volume usage
- `/api/health/ready (operator-authenticated)`, including the current-month result partition
- worker errors, queue depth and restricted readiness blob-deletion due count/age
- certificate renewal logs
- backup age and restore-test results

Changing `BLOB_DRIVER` to external S3-compatible storage does not copy existing objects.

## Security checklist

- Keep `.env` readable only by deployment operators.
- Use unique, randomly generated secrets and rotate exposed credentials.
- Restrict Google sign-in with `AUTH_ALLOWED_DOMAINS` when appropriate.
- Keep PostgreSQL and Redis unexposed.
- Keep direct app/RustFS ports and the RustFS console on loopback or a private network, and
  refuse the storage admin paths at the public proxy.
- Publish only ports 80/443 through the TLS proxy.
- Pin application and infrastructure images to reviewed versions or immutable digests.
- Patch the host and container images regularly.
- Store backups encrypted and separately from the deployment host.
- Test tenant access, upload, download, and restore behavior after infrastructure changes.

## Troubleshooting

Start with `docker compose ps -a`: the first service that exited non-zero is the cause.

### `migrate` exits non-zero

```bash
docker compose --env-file .env -f compose.yaml logs migrate
```

Check PostgreSQL health, `DATABASE_URL`-derived credentials, disk space, and checksum errors. Never
change an applied SQL migration to silence a checksum failure.

### Web or worker does not start

Both depend on a successful migration. Inspect `migrate` first, then the individual service logs.
Also inspect `db-provision`, `db-grants` and `rustfs-init`; a rejected privileged identity or failed
storage-denial check intentionally prevents startup, and `rustfs-init` names the check that failed. See the credential-isolation runbook.
Environment validation deliberately refuses to boot when required S3 credentials or limits are
invalid.

### Browser upload fails but deep health passes

Deep health uses the private `S3_ENDPOINT`; browsers use `S3_PUBLIC_ENDPOINT`. Confirm that the
public storage DNS/TLS route reaches RustFS, preserves `Host`, and accepts the upload size, and that
the page's origin is exactly `TRACEOPTIX_URL`: the bucket's CORS rule admits only that origin
(through the kit's proxy, uploads are same-origin and need no CORS). After changing
`TRACEOPTIX_URL`, run `up -d` so `rustfs-init` re-applies the rule. Also confirm the system clock is synchronized, because presigned
URLs expire.

### Google sign-in redirects incorrectly

Confirm `TRACEOPTIX_URL`, the Google authorized redirect URI, DNS, and proxy scheme all use the same
external HTTPS origin.

### Caddy cannot obtain certificates

Confirm both DNS records resolve publicly to the host, ports 80/443 reach Caddy, and `ACME_EMAIL`
is set. Review:

```bash
docker compose --env-file .env \
  -f compose.yaml -f compose.caddy.yaml \
  logs caddy
```

### RustFS console is unreachable

It is disabled by default and, when enabled, intentionally loopback-only. Use the SSH tunnel described above instead of changing the bind
to a public interface.

## Database measurement

Postgres preloads `pg_stat_statements` and enables I/O timing. The admin provisioning step
installs its objects in a restricted schema; runtime application grants do not include it.
Existing stacks need a coordinated Postgres recreation to apply the new startup arguments.

### Product display name

Set `TRACEOPTIX_BRAND_NAME="TRACE OPTIX"` in the Compose environment for the web runtime default.
Recreate the web service after changing it; no image rebuild is needed. A saved override under
**Super administration → Branding** takes precedence. Reset that override to use the deployment
value again. The icon, package identifiers, CI configuration and service names remain unchanged.
