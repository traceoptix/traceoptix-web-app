# Runtime credential isolation (R05)

This runbook applies to the **production Compose stack's dedicated database and bucket**.
It does not silently convert a native developer database or rotate live deployment secrets.
No application schema migration is required; these are deployment roles, grants and identities.

## Which process receives which credential?

| Process | Database identity | Object storage | Other secrets |
| --- | --- | --- | --- |
| `postgres`, `db-provision` | Infrastructure administrator (`POSTGRES_USER`, defaults to `traceoptix`) | None | Provisioner receives the three new DB passwords |
| `migrate`, `maintenance`, `db-grants` | `traceoptix_migrate`: non-superuser schema owner | None | No Redis, OAuth or session secrets |
| `web` | `traceoptix_web`: application DML, sequence use, no DDL | Bucket-scoped runtime identity | Redis and web authentication secrets |
| `worker` | `traceoptix_worker`: application DML, sequence use, no DDL | Same bucket-scoped runtime identity | Redis; no OAuth/session secrets |
| `rustfs`, `rustfs-init` | None | Storage root; initializer provisions runtime identity | Initializer also receives the runtime storage key |

Runtime DB roles are not superusers, cannot create databases/roles, bypass RLS, replicate,
assume the migration role, create schema objects or truncate tables. They can read/write app
tables across tenants: this is infrastructure isolation, **not** replacement of application
tenant checks or per-table authorization. R12 tracks lower-layer tenant isolation separately.
The migration ledger is read-only to runtime roles. Defaults grant runtime access to future
tables/sequences created by `traceoptix_migrate`, including new result partitions.

The schema owner can alter all application schema objects; it is intentionally privileged and
must be protected as a control-plane identity. It is not a PostgreSQL cluster administrator.
The dedicated maintenance process receives no Redis messages or uploaded bytes: it performs
only the fixed partition/retention/stalled-run task on startup and every six hours, restarting
on failure. Run only one maintenance replica. It retains normal partition-retention behavior,
including dropping partitions older than the configured retention period.

The RustFS policy (`rustfs-runtime-policy.json`) allows list/location for one bucket and
get/put/delete for its objects. Explicit denies prevent admin operations, access outside that
bucket and non-required actions inside it, even if another policy accidentally grants more. It
does not permit bucket creation/deletion, policy/CORS changes or user management.

`rustfs-init` runs on every `up`, on the pinned RustFS image itself, and talks to the RustFS admin
API with SigV4-signed `curl`. It binds exactly that policy to the runtime identity, then refuses to
let the application start unless it proves, against the live server:

- the identity can list, write, read and delete in its own bucket;
- every administration request is refused with **403** (the RustFS and the MinIO-compatible
  admin routes) — any other status, including a server error, counts as unsafe;
- it cannot change its own bucket's CORS, create buckets, or read or write a private probe bucket
  created for the check and removed afterwards;
- it belongs to no group, since a group can grant policies back (RustFS applies group policies).

It also refuses placeholder secrets, root and runtime credentials that match, non-URL-safe values,
and secrets shorter than 24 characters. The bucket's CORS rule admits only the `TRACEOPTIX_URL` origin.
Keep RustFS at the version the kit pins: its isolation was verified for that version; unsupported policy syntax
must fail initialization, not be replaced with broad access.

Redis still uses its existing shared application password; command/key ACL isolation is not
implemented by this change. Docker-host operators and the deployment `.env` still hold all
secrets. Container environment access must remain restricted.

## Fresh install

Follow the main [deployment runbook](README.md), replacing every example secret with a distinct
URL-safe value (generate each with `openssl rand -hex 32`). New settings are:

- `TRACEOPTIX_DB_MIGRATION_PASSWORD`
- `TRACEOPTIX_DB_WEB_PASSWORD`
- `TRACEOPTIX_DB_WORKER_PASSWORD`
- `TRACEOPTIX_S3_ACCESS_KEY_ID` (a new dedicated identity)
- `TRACEOPTIX_S3_SECRET_ACCESS_KEY`

Database passwords must differ from each other and from `POSTGRES_PASSWORD`, and be at least
24 characters. Storage identity and secret must differ from RustFS root. Do not add any of these
to the Playwright reporter's environment.

Startup ordering is enforced: `db-provision` → `migrate` → `db-grants` → application/maintenance;
application also waits for Redis and `rustfs-init`. Migrations no longer require storage or Redis
credentials. The migration service installs extensions using the non-superuser owner's database
CREATE permission; the runtime users receive CONNECT only, not CREATE/TEMPORARY.

## Upgrade an existing production stack

1. Back up PostgreSQL, object storage and deployment configuration, and verify restore access. Keep the
   current root/admin credentials until the new identities are proven. Do not reset volumes.
2. Update the checkout/images and add the five settings above to the existing private
   `.env`; set `POSTGRES_USER` and `POSTGRES_DB` to the actual existing
   administrator and database names, and preserve `BLOB_BUCKET` and Compose volume names.
   Fresh-install defaults are `traceoptix` and `traceoptix-artifacts`; changing defaults does
   not rename an initialized database, role or bucket.
   Use fresh dedicated role/storage identities, not names shared with another application.
3. Stop old processes before transferring ownership or changing passwords:

   ```bash
   docker compose --env-file .env -f compose.yaml stop web worker maintenance
   ```

4. Explicitly run provisioning and migration on **every upgrade** (successful one-shot containers
   from an earlier run are not proof the current grants/migrations have run). Add your normal
   source-build overlay when building local images, and build/pull images first:

   ```bash
   # Apply PostgreSQL measurement startup flags during this coordinated outage.
   docker compose --env-file .env -f compose.yaml up -d postgres
   docker compose --env-file .env -f compose.yaml run --rm db-provision
   docker compose --env-file .env -f compose.yaml run --rm rustfs-init
   docker compose --env-file .env -f compose.yaml run --rm migrate
   docker compose --env-file .env -f compose.yaml run --rm db-grants
   docker compose --env-file .env -f compose.yaml up -d
   ```

   The provisioner transfers existing non-extension public tables, sequences and functions to
   the migration owner, without rewriting data or migration checksums. It intentionally avoids
   `REASSIGN OWNED`, which can also transfer shared objects outside this database. **Do not run
   this provisioner against a shared database/public schema.** Existing privileged/member roles
   are rejected rather than silently demoted. After a failure, keep runtime services stopped,
   correct the cause and rerun; don't bypass the grants dependency.

5. Audit resolved configuration without printing secrets:

   ```bash
   docker compose -f compose.yaml config --quiet
   ```

6. Check `db-provision`, `migrate`, `db-grants`, `rustfs-init` logs for success. Confirm maintenance
   creates future partitions. Test Google sign-in, live reporter publishing, manual XML/ZIP upload,
   download and run deletion. Verify runtime DB roles still cannot perform DDL or edit the ledger.
7. Rotate the former shared PostgreSQL and storage root credentials after successful rollout, keeping
   a tested recovery credential. **Editing `POSTGRES_PASSWORD` does not change the password of an
   existing PostgreSQL role/volume**: change it using an administrator session (for example psql's
   interactive `\password <POSTGRES_USER>` for the configured administrator), then update `.env` and recreate relevant containers.
   Rotate the RustFS root by changing `RUSTFS_ROOT_PASSWORD` and recreating `rustfs` and `rustfs-init`.
   Re-run the initializer to verify the restricted user remains valid. Never paste secrets into
   shell history, command arguments or deployment logs.

If a new runtime password is needed, stop its users, update `.env`, rerun provisioning/grants and
recreate containers; `docker compose restart` alone does not reload changed environment values.
For storage identity rotation, provision a new dedicated key, recreate web/worker and verify both
paths before disabling the previous runtime identity through an admin session. Do not disable
root recovery access or delete an identity still in use by another service.

## Local development and validation

Production disables `TRACEOPTIX_WORKER_MAINTENANCE`; setting it true in production fails startup.
Native/local development may explicitly set it true to retain the combined worker. The root
`.env.example` and current local `.env` do so. That mode still needs a schema-capable development
database user and is not the hardened production deployment. External production deployments
must launch `node dist/scripts/maintenance.js` separately with their schema-owner `DATABASE_URL`.

Database tests and configuration checks can run without Docker. A real Compose/RustFS rehearsal
is still required before deploying; static policy/signature checks alone cannot certify a
provider's enforcement or container startup behavior.

## References

PostgreSQL defaults apply to the role actually creating new objects, not inherited roles:
[ALTER DEFAULT PRIVILEGES](https://www.postgresql.org/docs/current/sql-alterdefaultprivileges.html).
The ownership-transfer scope is documented under
[REASSIGN OWNED](https://www.postgresql.org/docs/current/sql-reassign-owned.html).
RustFS users, groups, policies and their admin API, including `Deny`, `NotAction` and
`NotResource`, are documented under
[Users, Groups, and Policies](https://docs.rustfs.com/administration/iam/policies). The enforcement this kit relies on was verified for the pinned version, and `rustfs-init` proves
it again on every start.
