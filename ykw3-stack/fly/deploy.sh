#!/usr/bin/env bash
# Deploys a Youmakai stack to Fly.io.
#
#   deploy.sh <app name> <dedicated IPv4> [repo dir]
#   deploy.sh --stage-only <empty dir> [repo dir]     only builds the upload folder, to inspect or test it
#
# [repo dir] is the checkout to deploy (default: the one holding this script). Its ykw3-stack/.env and
# nginx/certs go to Fly as secrets; they are never part of the uploaded image. Region: FLY_REGION (default lax).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
die() { echo "deploy: $*" >&2; exit 1; }

if [ "${1:-}" = --stage-only ]; then
	STAGE="${2:?empty dir}"; REPO="${3:-$HERE/../..}"; APP=youmakai; IP=
	mkdir -p "$STAGE"
	[ -z "$(ls -A "$STAGE")" ] || die "$STAGE is not empty"
else
	APP="${1:?usage: deploy.sh <app name> <dedicated IPv4> [repo dir]}"
	IP="${2:?dedicated IPv4 (fly ips allocate-v4 -a $APP)}"
	REPO="${3:-$HERE/../..}"
	[[ "$IP" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || die "$IP is not an IPv4 address"
	command -v fly >/dev/null || die "flyctl is not installed"
	STAGE="$(mktemp -d)"
	trap 'rm -rf "$STAGE"' EXIT
fi
REPO="$(cd "$REPO" && pwd)"
S="$REPO/ykw3-stack"
for f in .env nginx/certs/server.crt nginx/certs/server.key; do
	[ -f "$S/$f" ] || die "$S/$f is missing (run setup.sh there)"
done
for d in account friends; do
	[ -d "$S/vendor/$d" ] || die "$S/vendor/$d is missing (run setup.sh there, or deploy the checkout that has it)"
done

env_get() { sed -n "s/^$1=//p" "$S/.env" | tail -1; }
HTTPS_PORT="$(env_get NASC_PORT)"; HTTPS_PORT="${HTTPS_PORT:-443}"

# Only what the compose file builds or mounts; nothing secret, no game files
for d in ykw3-stack yo-kai-watch-3 yo-kai-watch-blasters-2; do
	rsync -a --exclude .git --exclude '.env*' --exclude nginx/certs --exclude dist --exclude node_modules \
		--exclude log --exclude fly --exclude '*.key' --exclude '*.pem' --exclude '*.bin' --exclude '*.cia' --exclude '*.3ds' \
		"$REPO/$d" "$STAGE/"
done
# The Fly files come from next to this script, so an older checkout can be deployed too
mkdir -p "$STAGE/ykw3-stack/fly"
cp "$HERE/entrypoint.sh" "$HERE/migrate.sh" "$STAGE/ykw3-stack/fly/"
chmod +x "$STAGE/ykw3-stack/fly/"*.sh
cp "$HERE/Dockerfile" "$STAGE/"

# fly.toml, with the ports this checkout's .env uses
{
	cat <<TOML
app = "$APP"
primary_region = "${FLY_REGION:-lax}"
swap_size_mb = 1024
kill_timeout = 60

[build]
dockerfile = "Dockerfile"

[mounts]
source = "ykw_data"
destination = "/data"
initial_size = "8gb"

[[vm]]
size = "shared-cpu-1x"
memory = "2gb"

[[restart]]
policy = "always"

# Logins and registration. Fly must not terminate TLS: the 3DS talks to our nginx and its certificate.
[[services]]
protocol = "tcp"
internal_port = $HTTPS_PORT
auto_stop_machines = "off"
auto_start_machines = false
min_machines_running = 1
[[services.ports]]
port = $HTTPS_PORT
handlers = ["proxy_proto"]
TOML
	# One authentication and one secure UDP port per server (.env name, then its default); unused ones are harmless
	for pair in YKW3_AUTH:60000 YKW3_SECURE:60001 YKWB2_AUTH:60002 YKWB2_SECURE:60003 FRIENDS_AUTH:60010 FRIENDS_SECURE:60011; do
		p="$(env_get "${pair%:*}_PORT")"
		p="${p:-${pair#*:}}"
		printf '\n[[services]]\nprotocol = "udp"\ninternal_port = %s\n[[services.ports]]\nport = %s\n' "$p" "$p"
	done
	# The standalone build's NAT check server
	if [ -d "$S/nncs" ]; then
		for p in 10025 10125 10225; do
			printf '\n[[services]]\nprotocol = "udp"\ninternal_port = %s\n[[services.ports]]\nport = %s\n' "$p" "$p"
		done
	fi
} > "$STAGE/fly.toml"

if [ -z "$IP" ]; then
	echo "staged $REPO in $STAGE"
	exit 0
fi

# Secrets go over stdin so they never show up in the process list
{
	printf 'YKW_ENV_B64=%s\n' "$(base64 -w0 "$S/.env")"
	printf 'YKW_TLS_CRT_B64=%s\n' "$(base64 -w0 "$S/nginx/certs/server.crt")"
	printf 'YKW_TLS_KEY_B64=%s\n' "$(base64 -w0 "$S/nginx/certs/server.key")"
	printf 'YKW_PUBLIC_IP=%s\n' "$IP"
} | fly secrets import --stage -a "$APP"

# One Machine only: the databases live on its volume
cd "$STAGE"
fly deploy --ha=false
