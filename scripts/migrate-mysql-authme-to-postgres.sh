#!/usr/bin/env bash
# Migrate ~2500 rows: MySQL/MariaDB authme -> PostgreSQL authme_db.authme
# Usage on server with both clients installed:
#
#   export MYSQL_HOST=127.0.0.1 MYSQL_PORT=3306 MYSQL_USER=authme_user \
#          MYSQL_PASSWORD='...' MYSQL_DATABASE=authme
#   export PG_HOST=127.0.0.1 PG_PORT=9820 PG_USER=authme_user \
#          PG_PASSWORD='...' PG_DATABASE=authme_db
#   bash scripts/migrate-mysql-authme-to-postgres.sh
#
set -euo pipefail

MYSQL_HOST="${MYSQL_HOST:-127.0.0.1}"
MYSQL_PORT="${MYSQL_PORT:-3306}"
MYSQL_USER="${MYSQL_USER:-authme_user}"
MYSQL_DATABASE="${MYSQL_DATABASE:-authme}"
MYSQL_TABLE="${MYSQL_TABLE:-authme}"

PG_HOST="${PG_HOST:-127.0.0.1}"
PG_PORT="${PG_PORT:-9820}"
PG_USER="${PG_USER:-authme_user}"
PG_DATABASE="${PG_DATABASE:-authme_db}"

: "${MYSQL_PASSWORD:?Set MYSQL_PASSWORD}"
: "${PG_PASSWORD:?Set PG_PASSWORD}"

WORKDIR="${WORKDIR:-/tmp/authme-migrate}"
EXPORT_FILE="${WORKDIR}/authme_export.tsv"
mkdir -p "$WORKDIR"

echo "==> 1/4 Export from MySQL (${MYSQL_HOST}:${MYSQL_PORT}/${MYSQL_DATABASE}.${MYSQL_TABLE})"

# Detect registration date column name (regdate vs registrationdate)
REG_COL=$(mysql -h"$MYSQL_HOST" -P"$MYSQL_PORT" -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" -N -e \
  "SELECT column_name FROM information_schema.columns
   WHERE table_schema='${MYSQL_DATABASE}' AND table_name='${MYSQL_TABLE}'
   AND column_name IN ('regdate','registrationdate')
   ORDER BY FIELD(column_name,'registrationdate','regdate') LIMIT 1;")

LOGGED_COL=$(mysql -h"$MYSQL_HOST" -P"$MYSQL_PORT" -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" -N -e \
  "SELECT column_name FROM information_schema.columns
   WHERE table_schema='${MYSQL_DATABASE}' AND table_name='${MYSQL_TABLE}'
   AND column_name IN ('isLogged','islogged') LIMIT 1;")

SESSION_COL=$(mysql -h"$MYSQL_HOST" -P"$MYSQL_PORT" -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" -N -e \
  "SELECT column_name FROM information_schema.columns
   WHERE table_schema='${MYSQL_DATABASE}' AND table_name='${MYSQL_TABLE}'
   AND column_name IN ('hasSession','hassession') LIMIT 1;")

REG_COL="${REG_COL:-regdate}"
LOGGED_COL="${LOGGED_COL:-isLogged}"
SESSION_COL="${SESSION_COL:-hasSession}"

mysql -h"$MYSQL_HOST" -P"$MYSQL_PORT" -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" -N -B -e "
SELECT
  id, username, password,
  IFNULL(totp,''), IFNULL(ip,''), IFNULL(lastlogin,''),
  IFNULL(${REG_COL},0), IFNULL(regip,''),
  IFNULL(x,0), IFNULL(y,0), IFNULL(z,0),
  IFNULL(world,'world'), IFNULL(yaw,''), IFNULL(pitch,''),
  IFNULL(email,''), IFNULL(${LOGGED_COL},0),
  IFNULL(realname, username), IFNULL(salt,''),
  IFNULL(${SESSION_COL},0)
FROM ${MYSQL_TABLE}
ORDER BY id;
" > "$EXPORT_FILE"

ROWS=$(wc -l < "$EXPORT_FILE" | tr -d ' ')
echo "    Exported ${ROWS} rows -> ${EXPORT_FILE}"

echo "==> 2/4 Prepare PostgreSQL staging table"
export PGPASSWORD="$PG_PASSWORD"

psql -h "$PG_HOST" -p "$PG_PORT" -U "$PG_USER" -d "$PG_DATABASE" -v ON_ERROR_STOP=1 <<'EOSQL'
TRUNCATE authme RESTART IDENTITY;

DROP TABLE IF EXISTS authme_staging;
CREATE TABLE authme_staging (
  id INTEGER,
  username VARCHAR(255),
  password VARCHAR(255),
  totp VARCHAR(32),
  ip VARCHAR(40),
  lastlogin BIGINT,
  registrationdate BIGINT,
  regip VARCHAR(40),
  x DOUBLE PRECISION,
  y DOUBLE PRECISION,
  z DOUBLE PRECISION,
  world VARCHAR(255),
  yaw REAL,
  pitch REAL,
  email VARCHAR(255),
  islogged SMALLINT,
  realname VARCHAR(255),
  salt VARCHAR(255),
  hassession SMALLINT
);
EOSQL

echo "==> 3/4 Load TSV and insert into authme"
psql -h "$PG_HOST" -p "$PG_PORT" -U "$PG_USER" -d "$PG_DATABASE" -v ON_ERROR_STOP=1 \
  -c "\\copy authme_staging FROM '${EXPORT_FILE}' WITH (FORMAT text, DELIMITER E'\\t', NULL '')"

psql -h "$PG_HOST" -p "$PG_PORT" -U "$PG_USER" -d "$PG_DATABASE" -v ON_ERROR_STOP=1 <<'EOSQL'
INSERT INTO authme (
  id, username, password, totp, ip, lastlogin,
  registrationdate, regdate, regip,
  x, y, z, world, yaw, pitch,
  email, islogged, realname, salt, hassession
)
SELECT
  id, username, password,
  NULLIF(totp, ''), NULLIF(ip, ''),
  NULLIF(lastlogin::text, '')::bigint,
  registrationdate, registrationdate, NULLIF(regip, ''),
  x, y, z, world,
  NULLIF(yaw::text, '')::real, NULLIF(pitch::text, '')::real,
  NULLIF(email, ''), islogged,
  realname, NULLIF(salt, ''), hassession
FROM authme_staging;

SELECT setval(
  pg_get_serial_sequence('authme', 'id'),
  COALESCE((SELECT MAX(id) FROM authme), 1)
);

DROP TABLE authme_staging;
EOSQL

echo "==> 4/4 Verify"
psql -h "$PG_HOST" -p "$PG_PORT" -U "$PG_USER" -d "$PG_DATABASE" -c \
  "SELECT COUNT(*) AS total, MIN(id) AS min_id, MAX(id) AS max_id FROM authme;"

echo "Done. Remove export if not needed: rm -f ${EXPORT_FILE}"
