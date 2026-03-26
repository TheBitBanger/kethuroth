#!/usr/bin/env bash
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
project_name="kethuroth_test"
env_file="$root_dir/.env"
env_backup=""
verify_db="kethuroth_test_verify"

log() {
  printf "\n==> %s\n" "$1"
}

cleanup() {
  docker compose -p "$project_name" -f "$root_dir/compose.yml" down -v >/dev/null 2>&1 || true
  rm -rf "$root_dir/backups"

  if [ -n "$env_backup" ]; then
    mv "$env_backup" "$env_file"
  else
    rm -f "$env_file"
  fi
}

trap cleanup EXIT

if [ -f "$env_file" ]; then
  env_backup="$env_file.bak"
  cp "$env_file" "$env_backup"
fi

cat > "$env_file" <<EOF
POSTGRES_USER=kethuroth
POSTGRES_PASSWORD=kethuroth
POSTGRES_DB=kethuroth_test
POSTGRES_HOST=db
POSTGRES_PORT=5432

BACKUP_SCHEDULE=0 5 * * *
BACKUP_RETENTION_DAYS=7
BACKUP_RETENTION_COUNT=30
BACKUP_UID=1000
BACKUP_GID=1000
TZ=UTC
BACKUP_PREFIX=kethuroth_test
EOF

mkdir -p "$root_dir/backups"

compose=(docker compose -p "$project_name" -f "$root_dir/compose.yml")

log "Starting database container"
"${compose[@]}" up -d db

for _ in $(seq 1 30); do
  if "${compose[@]}" exec -T db pg_isready -U kethuroth -d kethuroth_test >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

if ! "${compose[@]}" exec -T db pg_isready -U kethuroth -d kethuroth_test >/dev/null 2>&1; then
  echo "Database did not become ready" >&2
  exit 1
fi

log "Creating table and inserting initial data"
echo "Inserting first_row, second_row into backup_test"
"${compose[@]}" exec -T db psql -U kethuroth -d kethuroth_test -v ON_ERROR_STOP=1 -c "CREATE TABLE IF NOT EXISTS backup_test (id serial PRIMARY KEY, note text NOT NULL); TRUNCATE backup_test; INSERT INTO backup_test (note) VALUES ('first_row'), ('second_row');"

before_notes="$("${compose[@]}" exec -T db psql -U kethuroth -d kethuroth_test -tA -c "SELECT string_agg(note, ',' ORDER BY id) FROM backup_test;")"
echo "Reading from database: ${before_notes}"
if [ "$before_notes" != "first_row,second_row" ]; then
  echo "Unexpected seed data: $before_notes" >&2
  exit 1
fi

log "Creating backup"
"${compose[@]}" run --rm backup backup

mapfile -t dump_files < <(ls -1t "$root_dir/backups"/kethuroth_test_*.dump 2>/dev/null || true)
if [ "${#dump_files[@]}" -eq 0 ]; then
  echo "No backup dump created" >&2
  exit 1
fi

dump_file="${dump_files[0]}"
if [ ! -s "$dump_file" ]; then
  echo "Backup dump file is empty: $dump_file" >&2
  exit 1
fi
echo "Backup file: $dump_file"

log "Restoring dump into verification database"
"${compose[@]}" exec -T db psql -U kethuroth -d postgres -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS ${verify_db};"
"${compose[@]}" exec -T db psql -U kethuroth -d postgres -v ON_ERROR_STOP=1 -c "CREATE DATABASE ${verify_db};"

"${compose[@]}" run --rm -e POSTGRES_DB="$verify_db" backup restore "/backups/$(basename "$dump_file")"

verify_notes="$("${compose[@]}" exec -T db psql -U kethuroth -d "$verify_db" -tA -c "SELECT string_agg(note, ',' ORDER BY id) FROM backup_test;")"
echo "Reading from backup restore: ${verify_notes}"
if [ "$verify_notes" != "$before_notes" ]; then
  echo "Backup dump data mismatch: $verify_notes" >&2
  exit 1
fi

log "Mutating original database"
echo "Inserting third_row, fourth_row into backup_test"
"${compose[@]}" exec -T db psql -U kethuroth -d kethuroth_test -v ON_ERROR_STOP=1 -c "INSERT INTO backup_test (note) VALUES ('third_row'), ('fourth_row');"

after_notes="$("${compose[@]}" exec -T db psql -U kethuroth -d kethuroth_test -tA -c "SELECT string_agg(note, ',' ORDER BY id) FROM backup_test;")"
echo "Reading from database after mutation: ${after_notes}"
if [ "$after_notes" != "first_row,second_row,third_row,fourth_row" ]; then
  echo "Unexpected data after mutation: $after_notes" >&2
  exit 1
fi

log "Restoring backup"
"${compose[@]}" run --rm backup restore "/backups/$(basename "$dump_file")"

restored_notes="$("${compose[@]}" exec -T db psql -U kethuroth -d kethuroth_test -tA -c "SELECT string_agg(note, ',' ORDER BY id) FROM backup_test;")"
echo "Reading from database after restore: ${restored_notes}"
if [ "$restored_notes" != "first_row,second_row" ]; then
  echo "Restore did not revert data: $restored_notes" >&2
  exit 1
fi

echo "Backup/restore integration test passed."
