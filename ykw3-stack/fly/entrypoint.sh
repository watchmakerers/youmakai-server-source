#!/bin/bash
# Fly Machine entrypoint: writes the secrets to files, starts dockerd with its data on the volume, restores a
# database dump if one is waiting, and brings the compose stack up with two Fly-specific changes:
#   - UDP ports are published on fly-global-services only, so replies leave from the address consoles sent to
#   - nginx reads the PROXY protocol, so logs and the gate's per-IP limits see the console's address, not Fly's
set -euo pipefail

STACK=/stack/ykw3-stack
RUN=/run/ykw
cd "$STACK"

for v in YKW_ENV_B64 YKW_TLS_CRT_B64 YKW_TLS_KEY_B64 YKW_PUBLIC_IP; do
	[ -n "${!v:-}" ] || { echo "ykw: $v is not set (deploy.sh sets it)" >&2; exit 1; }
done

(
	umask 077
	mkdir -p nginx/certs
	# PUBLIC_IP is where consoles are sent for the game servers: the app's dedicated IPv4, not the home address
	echo "$YKW_ENV_B64" | base64 -d | sed '/^PUBLIC_IP=/d' > .env
	printf '\nPUBLIC_IP=%s\n' "$YKW_PUBLIC_IP" >> .env
	echo "$YKW_TLS_CRT_B64" | base64 -d > nginx/certs/server.crt
	echo "$YKW_TLS_KEY_B64" | base64 -d > nginx/certs/server.key
)
unset YKW_ENV_B64 YKW_TLS_CRT_B64 YKW_TLS_KEY_B64

UDP_BIND="$(getent hosts fly-global-services | awk '$1 ~ /\./ { print $1; exit }' || true)"
[ -n "$UDP_BIND" ] || { echo "ykw: fly-global-services has no IPv4 address; UDP can't work" >&2; exit 1; }

# Unix socket only. The data root is on the volume so images, containers and database volumes survive restarts.
DOCKER_TLS_CERTDIR= dockerd-entrypoint.sh dockerd --data-root /data/docker &
DOCKERD=$!
for _ in $(seq 120); do
	docker info >/dev/null 2>&1 && break
	kill -0 "$DOCKERD" 2>/dev/null || { echo "ykw: dockerd exited" >&2; exit 1; }
	sleep 1
done
docker info >/dev/null

mkdir -p "$RUN"
export NNCS_BIND="$UDP_BIND" # the standalone stack's NAT check server uses host networking
sed 's|listen 443 ssl;|listen 443 ssl proxy_protocol;\n\tset_real_ip_from 0.0.0.0/0;\n\treal_ip_header proxy_protocol;|' \
	nginx/nasc.conf > "$RUN/nginx.conf"
grep -q proxy_protocol "$RUN/nginx.conf" || { echo "ykw: nginx/nasc.conf has no 'listen 443 ssl;' line to patch" >&2; exit 1; }

(
	umask 077 # the resolved config contains every secret from .env
	docker compose config --format json |
		jq --arg udp "$UDP_BIND" --arg conf "$RUN/nginx.conf" '
			(.services[].ports // [] | .[] | select(.protocol == "udp")).host_ip = $udp
			| (.services.nginx.volumes[] | select(.target == "/etc/nginx/conf.d/default.conf")).source = $conf' \
		> "$RUN/compose.json"
)
compose() { docker compose --project-directory "$STACK" -f "$RUN/compose.json" "$@"; }

compose build

# A dump uploaded to /data/restore (see migrate.sh) replaces the databases before anything can use them
if [ -f /data/restore/ready ]; then
	echo "ykw: restoring the databases from /data/restore"
	compose stop
	compose up -d --wait mongo postgres
	"$STACK/fly/migrate.sh" restore /data/restore "$RUN/compose.json"
	mv /data/restore "/data/restored-$(date -u +%Y%m%dT%H%M%SZ)"
fi

compose up -d --remove-orphans
echo "ykw: stack up, UDP on $UDP_BIND, game servers announced as $YKW_PUBLIC_IP"

trap 'compose stop; kill "$DOCKERD"; wait "$DOCKERD"; exit 0' TERM INT
compose logs -f --since 1m &
# If dockerd dies, exit so Fly restarts the Machine
wait "$DOCKERD"
exit 1
