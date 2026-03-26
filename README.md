# Kethuroth

Kethuroth is a small PostgreSQL backup container meant to be reused across
Django (or any Postgres-backed) deployments.

## Install (Docker Compose)

Add the `backup` service to any existing Compose stack that runs Postgres. You
only need the `backup` service definition and the `BACKUP_*` + `POSTGRES_*` env
vars in the same `.env` file used by your stack.

Minimal add-on (only the backup service):

```yaml
  backup:
    image: ghcr.io/thebitbanger/kethuroth:v0.1.0
    restart: unless-stopped
    env_file: .env
    depends_on:
      - db
    user: "${BACKUP_UID:-1000}:${BACKUP_GID:-1000}"
    volumes:
      - ./backups:/backups
```

Minimal env vars (add to your stack's `.env`):

```
POSTGRES_USER=app
POSTGRES_PASSWORD=app
POSTGRES_DB=app
POSTGRES_HOST=db
POSTGRES_PORT=5432

BACKUP_SCHEDULE=0 5 * * *
BACKUP_RETENTION_DAYS=7
BACKUP_RETENTION_COUNT=30
BACKUP_UID=1000
BACKUP_GID=1000
TZ=UTC
```

Example `compose.yml` (add the `backup` service to your stack):

```yaml
services:
  db:
    image: postgres:16
    restart: unless-stopped
    env_file: .env
    volumes:
      - pgdata:/var/lib/postgresql/data

  backup:
    image: ghcr.io/thebitbanger/kethuroth:v0.1.0
    restart: unless-stopped
    env_file: .env
    depends_on:
      - db
    user: "${BACKUP_UID:-1000}:${BACKUP_GID:-1000}"
    volumes:
      - ./backups:/backups

volumes:
  pgdata:
```

Example `.env`:

```
POSTGRES_USER=app
POSTGRES_PASSWORD=app
POSTGRES_DB=app
POSTGRES_HOST=db
POSTGRES_PORT=5432

BACKUP_SCHEDULE=0 5 * * *
BACKUP_RETENTION_DAYS=7
BACKUP_RETENTION_COUNT=30
BACKUP_UID=1000
BACKUP_GID=1000
TZ=UTC
```

Start the backup service:

```
docker compose up -d
```

## Configuration

Required environment variables:

- `POSTGRES_USER`
- `POSTGRES_PASSWORD`

Optional environment variables:

- `POSTGRES_HOST` (default `db`)
- `POSTGRES_PORT` (default `5432`)
- `POSTGRES_DB` (default `postgres`)
- `BACKUP_DIR` (default `/backups`)
- `BACKUP_PREFIX` (default to `POSTGRES_DB`)
- `BACKUP_SCHEDULE` (cron format, default `0 5 * * *`)
- `BACKUP_RETENTION_DAYS` (default `7`)
- `BACKUP_RETENTION_COUNT` (default `30`)
- `BACKUP_UID` / `BACKUP_GID` (optional, to avoid root-owned files)
- `TZ` (default `UTC`)

## Operations

Scheduled backups run on `BACKUP_SCHEDULE`. To check health status:

```
docker compose ps
```

On-demand backup:

```
docker compose run --rm backup backup
```

Restore:

Stop any app services that use the database, then run:

```
docker compose run --rm backup restore /backups/<dump file>.dump
```

## Development and tests

Development is done from a cloned repo. The test harness is not shipped inside
the container image, so there is no path to run tests unless you are working on
this repository.

Do not run tests against a production database.

1. Copy the example env file:

```
cp .env.example .env
```

2. Start Postgres + backup service:

```
docker compose up -d
```

3. Run the integration test (creates data, takes a backup, restores, verifies):

```
./scripts/test-backup.sh
```

## Image

Images are published to:

```
ghcr.io/thebitbanger/kethuroth:vX.Y.Z
```
