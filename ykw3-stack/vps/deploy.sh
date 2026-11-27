#!/usr/bin/env bash
# Puts the stack on a VPS (Ubuntu or Debian, root login by SSH key), or updates it there. Runs on your PC.
#
#   deploy.sh <server IPv4> [repo dir]
#
# [repo dir] is the checkout to deploy (default: the one holding this script). Its ykw3-stack/.env and nginx/certs are
# copied to the server over SSH, with PUBLIC_IP set to the server's address. SSH_PORT if not 22.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
die() { echo "deploy: $*" >&2; exit 1; }

IP="${1:?usage: deploy.sh <server IPv4> [repo dir]}"
[[ "$IP" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || die "$IP is not an IPv4 address"
REPO="$(cd "${2:-$HERE/../..}" && pwd)"
S="$REPO/ykw3-stack"
for f in .env nginx/certs/server.crt nginx/certs/server.key; do
	[ -f "$S/$f" ] || die "$S/$f is missing (run setup.sh there)"
done
for d in account friends; do
	[ -d "$S/vendor/$d" ] || die "$S/vendor/$d is missing (run setup.sh there)"
done
[ -d "$S/nncs" ] || die "$S is not the standalone stack"

env_get() { sed -n "s/^$1=//p" "$S/.env" | tail -1; }
port() { local v; v="$(env_get "$1")"; echo "${v:-$2}"; }
HTTPS_PORT="$(port NASC_PORT 443)"
UDP_PORTS="$(port YKW3_AUTH_PORT 60000) $(port YKW3_SECURE_PORT 60001) $(port YKWB2_AUTH_PORT 60002)
	$(port YKWB2_SECURE_PORT 60003) $(port FRIENDS_AUTH_PORT 60010) $(port FRIENDS_SECURE_PORT 60011) 10025 10125"

SSH=(ssh -p "${SSH_PORT:-22}" -o BatchMode=yes -o ConnectTimeout=15)
remote() { "${SSH[@]}" "root@$IP" "$@"; }
remote true || die "can't log in with a key. First run: ssh-copy-id -p ${SSH_PORT:-22} root@$IP"

DEST=/opt/youmakai
remote 'cat > /root/youmakai-bootstrap.sh' < "$HERE/bootstrap.sh"
# shellcheck disable=SC2086
remote bash /root/youmakai-bootstrap.sh "$HTTPS_PORT" $UDP_PORTS

# Only what the compose file builds or mounts; no secrets, no game files
remote "mkdir -p $DEST"
for d in ykw3-stack yo-kai-watch-3 yo-kai-watch-blasters-2; do
	rsync -rlpt --delete -e "${SSH[*]}" --exclude .git --exclude '.env*' --exclude nginx/certs --exclude dist \
		--exclude node_modules --exclude log --exclude '*.key' --exclude '*.pem' --exclude '*.bin' --exclude '*.cia' \
		--exclude '*.3ds' "$REPO/$d" "root@$IP:$DEST/"
done

# If the address is on the server itself (not behind NAT), the NAT check server binds it, so its answers name it
nncs_bind=0.0.0.0
if remote "ip -4 -o address show | grep -qF ' $IP/'"; then nncs_bind=$IP; fi

# Secrets go over stdin so they never show up in a process list
{ sed '/^PUBLIC_IP=/d; /^NNCS_BIND=/d' "$S/.env"; printf '\nPUBLIC_IP=%s\nNNCS_BIND=%s\n' "$IP" "$nncs_bind"; } |
	remote "umask 077; cat > $DEST/ykw3-stack/.env && chmod 600 $DEST/ykw3-stack/.env"
remote "mkdir -p $DEST/ykw3-stack/nginx/certs"
remote "cat > $DEST/ykw3-stack/nginx/certs/server.crt" < "$S/nginx/certs/server.crt"
remote "umask 077; cat > $DEST/ykw3-stack/nginx/certs/server.key && chmod 600 $DEST/ykw3-stack/nginx/certs/server.key" \
	< "$S/nginx/certs/server.key"

echo "deploy: building and starting (the first time takes several minutes)"
# nginx only reads its config and certificate when it starts
remote "cd $DEST/ykw3-stack && docker compose up -d --build --remove-orphans --quiet-pull && docker compose restart nginx"

# Checks from this PC, so they also cover the host's network
code=
for _ in $(seq 24); do
	code="$(curl -sk -m 10 -o /dev/null -w '%{http_code}' "https://$IP:$HTTPS_PORT/ac" || true)"
	[ "$code" = 404 ] && break
	sleep 5
done
[ "$code" = 404 ] || die "the web port answered ${code:-nothing} (expected 404); on the server: cd $DEST/ykw3-stack && docker compose logs"
echo "ok: web port answers"
python3 -I - "$IP" <<'PY' || die "the NAT check server didn't answer: UDP 10025/10125 may be blocked"
import socket, struct, sys
for port in (10025, 10125):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(3)
    for attempt in range(3):
        s.sendto(struct.pack(">4I", 1, 0, 0, 0), (sys.argv[1], port))
        try:
            data = s.recvfrom(64)[0]
            break
        except socket.timeout:
            if attempt == 2:
                raise
    assert len(data) == 16 and data[:4] == b"\0\0\0\1", data
PY
echo "ok: NAT check server answers over UDP"
sleep 20
stopped="$(remote "cd $DEST/ykw3-stack && docker compose ps -a --format '{{.Service}} {{.State}}'" |
	awk '$2 != "running" && $1 != "postgres-init"')"
[ -z "$stopped" ] || die "not running: $stopped"
echo "ok: every service is running"
echo "deploy: done, server at $IP"
