#!/usr/bin/env bash
# Platform-expansion migration rehearsal on a THROWAWAY local PostgreSQL.
#
#   1. start a new container (never an existing database);
#   2. bring it to the production state (the first 26 migrations);
#   3. load synthetic financial data and take checksums;
#   4. apply the six new migrations (prisma migrate deploy) and compare;
#   5. run each down.sql in reverse order, compare the schema with the
#      production state and the checksums again;
#   6. apply the six migrations once more (re-runnable after a rollback);
#   7. remove the container.
#
# Usage (from backend/nestjs):  bash scripts/rehearsal/rehearse-platform-expansion.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
MIGRATIONS="$ROOT/prisma/migrations"
NAME=yallacash-expansion-rehearsal-pg
PORT=55434
DB=yallacash_rehearsal
PRODUCTION_LAST=20261215000000_account_deletion
OUT="${REHEARSAL_OUT:-$(mktemp -d)}"
mkdir -p "$OUT"

# Every Prisma command below gets this URL explicitly; .env is never used.
export DATABASE_URL="postgresql://rehearsal@127.0.0.1:${PORT}/${DB}"

psql_c() { docker exec -i "$NAME" psql -X -q -v ON_ERROR_STOP=1 -U rehearsal -d "$DB" "$@"; }
checksums() { psql_c -A -t -F ' | ' < "$HERE/financial-checksums.sql"; }
schema_dump() {
  docker exec "$NAME" pg_dump -U rehearsal -d "$DB" --schema-only --no-owner --no-privileges \
    --exclude-table=_prisma_migrations | grep -v '^--' | grep -Ev '^\\(un)?restrict ' | sed '/^$/d'
}
cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT

echo "== 1. throwaway container $NAME on 127.0.0.1:$PORT"
cleanup
docker run -d --name "$NAME" -e POSTGRES_USER=rehearsal -e POSTGRES_HOST_AUTH_METHOD=trust \
  -e POSTGRES_DB="$DB" -p "127.0.0.1:${PORT}:5432" postgres:16-alpine >/dev/null
for _ in $(seq 1 60); do
  docker exec "$NAME" pg_isready -U rehearsal -d "$DB" >/dev/null 2>&1 && break
  sleep 1
done
sleep 2

echo "== 2. production state: migrations up to $PRODUCTION_LAST"
mapfile -t ALL < <(ls "$MIGRATIONS" | grep '^20' | sort)
PROD=()
NEW=()
for m in "${ALL[@]}"; do
  if [[ "$m" > "$PRODUCTION_LAST" ]]; then NEW+=("$m"); else PROD+=("$m"); fi
done
echo "   production migrations: ${#PROD[@]}, new: ${#NEW[@]} (${NEW[*]})"
for m in "${PROD[@]}"; do
  psql_c < "$MIGRATIONS/$m/migration.sql" >/dev/null
  (cd "$ROOT" && npx prisma migrate resolve --applied "$m" >/dev/null 2>&1)
done
schema_dump > "$OUT/schema-production.sql"

echo "== 3. synthetic data and checksums before"
psql_c < "$HERE/seed-production-state.sql" >/dev/null
checksums > "$OUT/checksums-before.txt"
cat "$OUT/checksums-before.txt"

echo "== 4. prisma migrate deploy (the new migrations)"
(cd "$ROOT" && npx prisma migrate deploy 2>&1 | tail -n 3)
checksums > "$OUT/checksums-after-migrate.txt"
diff "$OUT/checksums-before.txt" "$OUT/checksums-after-migrate.txt" \
  && echo "   financial checksums identical after migration"
(cd "$ROOT" && npx prisma migrate diff --from-url "$DATABASE_URL" \
  --to-schema-datamodel prisma/schema.prisma --script) > "$OUT/drift-after-migrate.sql"
if grep -qv '^-- This is an empty migration.$' <(sed '/^$/d' "$OUT/drift-after-migrate.sql"); then
  echo "   DRIFT between the migrated database and schema.prisma:"; cat "$OUT/drift-after-migrate.sql"; exit 1
fi
echo "   no drift against schema.prisma"

echo "== 5. rollback: down.sql in reverse order"
for (( i=${#NEW[@]}-1; i>=0; i-- )); do
  m="${NEW[$i]}"
  psql_c < "$MIGRATIONS/$m/down.sql" >/dev/null
  echo "   rolled back $m"
done
checksums > "$OUT/checksums-after-rollback.txt"
diff "$OUT/checksums-before.txt" "$OUT/checksums-after-rollback.txt" \
  && echo "   financial checksums identical after rollback"
schema_dump > "$OUT/schema-after-rollback.sql"
if diff "$OUT/schema-production.sql" "$OUT/schema-after-rollback.sql" > "$OUT/schema-rollback.diff"; then
  echo "   schema identical to the production state"
else
  echo "   schema differences after rollback (expected: added enum values only):"
  cat "$OUT/schema-rollback.diff"
fi
left=$(psql_c -A -t -c "SELECT count(*) FROM \"_prisma_migrations\" WHERE migration_name > '$PRODUCTION_LAST'")
echo "   new migrations still recorded: $left"

echo "== 6. migrate again after the rollback"
(cd "$ROOT" && npx prisma migrate deploy 2>&1 | tail -n 1)
checksums > "$OUT/checksums-after-remigrate.txt"
diff "$OUT/checksums-before.txt" "$OUT/checksums-after-remigrate.txt" \
  && echo "   financial checksums identical after re-migration"

echo "== done; outputs in $OUT"
