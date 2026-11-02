# PostgreSQL Backup and Restore for Service Migration

This guide replaces the old root-level `code_snippets/database-backup.sh` and `database-restore.sh` one-liners with portable scripts that work against arbitrary PostgreSQL hosts.

## Canonical scripts

- `docs/operations/scripts/postgres_backup.sh`
- `docs/operations/scripts/postgres_restore.sh`

Both scripts use the standard PostgreSQL client environment variables:

- `PGHOST`
- `PGPORT`
- `PGUSER`
- `PGPASSWORD`
- `PGDATABASE`

## 1) Back up a source database

Example:

```bash
export PGHOST=source-db.example.com
export PGPORT=5432
export PGUSER=postgres
export PGPASSWORD='replace-me'
export PGDATABASE=notechondria

bash docs/operations/scripts/postgres_backup.sh ./backups/notechondria-$(date +%Y%m%d-%H%M%S).dump
```

The script creates a **custom-format** dump suitable for `pg_restore`.

## 2) Restore into a target database

Example:

```bash
export PGHOST=target-db.example.com
export PGPORT=5432
export PGUSER=postgres
export PGPASSWORD='replace-me'
export PGDATABASE=notechondria

bash docs/operations/scripts/postgres_restore.sh ./backups/notechondria-20260404-060000.dump
```

By default the restore script runs with:
- `--clean`
- `--if-exists`
- `--no-owner`
- `--no-privileges`

That makes it safer for cross-host migration where roles and ownership differ.

## 3) Create the target database first when needed

If the target database does not already exist, create it first:

```bash
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" "$PGDATABASE"
```

If your managed host does not allow `createdb`, create the empty database from the provider dashboard first, then run the restore.

## 4) Common migration pattern

### Source host

```bash
export PGHOST=old-db.example.com
export PGPORT=5432
export PGUSER=postgres
export PGPASSWORD='old-password'
export PGDATABASE=notechondria
bash docs/operations/scripts/postgres_backup.sh ./backups/notechondria.dump
```

### Target host

```bash
export PGHOST=new-db.example.com
export PGPORT=5432
export PGUSER=postgres
export PGPASSWORD='new-password'
export PGDATABASE=notechondria
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" "$PGDATABASE" || true
bash docs/operations/scripts/postgres_restore.sh ./backups/notechondria.dump
```

## 5) Verification after restore

```bash
psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$PGDATABASE" -c '\dt'
psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$PGDATABASE" -c 'select count(*) from django_migrations;'
```

For app-level verification after restore:

```bash
cd backend
python manage.py migrate --noinput
python manage.py check
```

## Why the old snippets were replaced

The old snippets were too thin to be safe or reusable:
- hard-coded assumptions like `postgres`
- no guardrails
- no docs around credentials or target database prep
- not clearly tied to migration workflows

These replacement scripts are still simple, but they are at least portable, parameterized, and documented.

## Northflank to local Jenkins preparation (2026-10-30)

The local runtime remains a GitHub-main/webhook Jenkins deployment. Migration
changes data volumes and the private local env; it does not replace SCM with
local source and does not connect the local app to the production database.

Cloudflare preparation is complete: 1,014 R2 objects (624 media, 390 static;
56,379,831 bytes) were downloaded using `prod.env`, verified for size and
checksum, and imported into the existing local Docker volumes. The `media/`
and `static/` key prefixes map to `/home/mediafiles/` and `/home/staticfiles/`.
All 624 media files were verified again through the local HTTP gateway.
Original local data was backed up before import. Cloudflare objects were not
changed or deleted; the local app keeps its local filesystem storage config.

Private evidence lives under ignored `logs/migration/`. `latest-run` points to
the timestamped download, SHA-256 manifest, operation scripts, logs and status.
`local-before/` contains the original local custom-format PostgreSQL dump and
both original volume tar archives, with backup checksums. These contain private
data and must not be committed or shared as public artifacts.

**Production database import completed on 2026-11-01 (America/Los_Angeles).**
The owner supplied external TLS port 27903; the previous 5432 endpoint was not
publicly reachable. The private prod.env reference now contains the reachable
port. Local application connectivity still uses its own PostgreSQL service.

For a subsequent refresh or final cutover:

1. Preserve another local backup if any local data changed. Quiesce local
   writes and avoid concurrent Jenkins deployment during restore.
2. Take a consistent remote pg_dump snapshot using a client compatible with
   the remote PostgreSQL version, then restore into a new local staging
   database with no ownership/ACL transfer. Keep the current local database
   available for rollback.
3. Compare table/row counts, user IDs, note IDs, foreign keys, migrations,
   sequences, and referenced media keys. Audit embedded production media URLs;
   downloaded files alone do not rewrite URLs stored in Markdown.
4. Switch the local app only after staging verification. Account for
   bootstrap_platform resetting the env-named admin password and startup
   clearing application sessions; preserve the intended production account
   identity and credentials.
5. Before the actual cutover, pause production writes and capture a final
   database snapshot plus an R2 delta. Reconcile and verify again. The earlier
   asset download is a preparation snapshot, not a live replication stream.
6. Verify the local app, auth callbacks, uploads, and public routing before
   retiring Northflank. Do not delete the source database or bucket until the
   owner confirms the cutover and rollback retention.

## Verified import result (2026-11-01)

The source runs PostgreSQL 18.4; the local target runs PostgreSQL 15.19.
A PostgreSQL 18 client took a custom-format dump using an exported read-only
transaction snapshot. The same snapshot supplied the comparison fingerprints.
The dump was restored transactionally into a new local staging database.

Only provider-specific metadata was omitted: pg_stat_statements and
pg_stat_kcache extensions/comments, the pooler schema, and its user_lookup
function. PostgreSQL 18's session-only transaction_timeout setting was omitted
from the PostgreSQL 15 restore SQL. All application data and constraints were
retained. All 32 table fingerprints, 779 rows, sequence states and validated
constraints matched the source snapshot before switching the local app.

The imported database is now local `notechondria`: 2 users, 230 notes,
4 courses. The previous local database remains in the same cluster as
`notechondria_local_before_20261101`. Fresh local database and media/static
backups, original production dump, filtered restore SQL, snapshot manifests,
and verification reports are private under `logs/migration/20261102T071931Z/`
(UTC directory name; `logs/migration/db-run` points there).

Startup verification confirmed the live database still matches all source
fingerprints and sequences. Django check/migration checks passed. Both users'
authenticated notes/courses/planner reads passed; an imported token also
successfully authenticated over the actual local HTTP gateway. The older
root api-key.env key returns 401 on both production and local; migration did
not rotate or replace API keys. All eight database FileField references are
present locally. A fresh R2 listing found no changes from the prior retrieval;
all 624 media files passed HTTP checksum checks again.

The private local env and both Jenkins agent/host copies use the production
Django signing secret but retain local database credentials. The admin
bootstrap password is empty so future deploys preserve imported account
password hashes instead of resetting the admin. The application uses the
same remote-built versioned image; no source snapshots were introduced.
Jenkins deployment jobs were disabled during the switch and restored afterward.

Northflank and the source database remain running and unmodified. This is a
point-in-time copy, not continuous replication. Pause source writes and repeat
a final dump/delta before shutdown. Public backend routing, existing browser
API-base preferences, and SSO callback origins must follow the cutover plan;
no DNS/FRP/provider shutdown changes were made during this import.
