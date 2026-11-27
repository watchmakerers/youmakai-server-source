#!/usr/bin/env bash
# Moves the databases (accounts, NEX passwords, matchmaking data) between servers.
#
#   migrate.sh dump <stack dir> <out dir>        on the home PC: dumps the running stack's databases
#   migrate.sh restore <dump dir> <compose file>  inside the Fly Machine (entrypoint.sh runs this)
#
# A dump holds every console's NEX password: keep it private and delete it once the new server works.
set -euo pipefail

POSTGRES_DBS="ykw3 ykwb2 friends"

dump() {
	local stack out
	stack="$(cd "${1:?stack dir}" && pwd)"
	umask 077
	mkdir -p "${2:?out dir}"
	out="$(cd "$2" && pwd)"
	cd "$stack"
	rm -f "$out/ready"
	docker compose exec -T mongo sh -c \
		'mongodump --quiet --archive --gzip --db ykw3 -u ykw3 -p "$MONGO_PASSWORD" --authenticationDatabase ykw3' \
		> "$out/mongo.archive.gz"
	local have
	have="$(docker compose exec -T postgres psql -U ykw3 -d ykw3 -Atc 'SELECT datname FROM pg_database')"
	local db
	for db in $POSTGRES_DBS; do
		grep -qx "$db" <<<"$have" || continue
		docker compose exec -T postgres pg_dump -U ykw3 -Fc "$db" > "$out/postgres-$db.dump"
	done
	touch "$out/ready"
	echo "dumped to $out:"
	ls -l "$out"
}

restore() {
	local dir="${1:?dump dir}" file="${2:?compose file}"
	compose() { docker compose --project-directory "$(dirname "$0")/.." -f "$file" "$@"; }
	[ -f "$dir/mongo.archive.gz" ] || { echo "no mongo.archive.gz in $dir" >&2; exit 1; }
	compose exec -T mongo sh -c \
		'mongorestore --quiet --drop --archive --gzip --nsInclude "ykw3.*" -u ykw3 -p "$MONGO_PASSWORD" --authenticationDatabase ykw3' \
		< "$dir/mongo.archive.gz"
	local db f
	for db in $POSTGRES_DBS; do
		f="$dir/postgres-$db.dump"
		[ -f "$f" ] || continue
		compose exec -T postgres psql -U ykw3 -d ykw3 -Atc "SELECT 1 FROM pg_database WHERE datname = '$db'" | grep -q 1 ||
			compose exec -T postgres createdb -U ykw3 "$db"
		compose exec -T postgres pg_restore -U ykw3 -d "$db" --clean --if-exists --no-owner --exit-on-error < "$f"
	done
	echo "restore finished"
}

case "${1:-}" in
dump) shift; dump "$@" ;;
restore) shift; restore "$@" ;;
*) echo "usage: migrate.sh dump <stack dir> <out dir> | restore <dump dir> <compose file>" >&2; exit 2 ;;
esac
