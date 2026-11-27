#!/usr/bin/env bash
# Runs the Fly image on this PC with throwaway secrets and checks it: build, startup, HTTPS behind the PROXY
# protocol, client addresses, UDP binding, and a database dump and restore. Never reads the real .env, certificate
# or databases (it only checks the real .env for whether Blasters 2 is on). Needs Docker; runs one privileged container (ykw-flytest) on its own network and removes it.
#
#   test-local.sh <repo dir>
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "${1:?repo dir}" && pwd)"
NAME=ykw-flytest
NET=ykw-flytest
IP=172.31.254.10

TMP="$(mktemp -d)"
cleanup() {
	docker rm -fv $NAME >/dev/null 2>&1 || true
	docker volume rm $NAME-data >/dev/null 2>&1 || true
	docker network rm $NET >/dev/null 2>&1 || true
	rm -rf "$TMP"
}
trap cleanup EXIT

# A stand-in checkout: the real sources, a made-up .env and certificate
FAKE="$TMP/repo"
mkdir -p "$FAKE"
for d in ykw3-stack yo-kai-watch-3 yo-kai-watch-blasters-2; do
	rsync -a --exclude .git --exclude '.env*' --exclude nginx/certs --exclude dist "$REPO/$d" "$FAKE/"
done
mkdir -p "$FAKE/ykw3-stack/nginx/certs"
openssl req -x509 -newkey rsa:2048 -sha256 -days 2 -nodes -subj /CN=test.invalid \
	-keyout "$FAKE/ykw3-stack/nginx/certs/server.key" -out "$FAKE/ykw3-stack/nginx/certs/server.crt" 2>/dev/null
hex() { openssl rand -hex "$1"; }
REGISTER_KEY=$(hex 16)
# The standalone build has its own NAT check server and friends server, and listens on 443
STANDALONE=; PORT=8443
[ -d "$REPO/ykw3-stack/nncs" ] && { STANDALONE=1; PORT=443; }
CLOCKWORK_KEY=$(hex 16)
cat > "$FAKE/ykw3-stack/.env" <<ENV
PUBLIC_IP=192.0.2.1
NASC_PORT=$PORT
YKW3_AUTH_PORT=60000
YKW3_SECURE_PORT=60001
YKW3_GAME_SERVER_ID=00191000
YKW3_TITLE_IDS=0004000000191000
REGISTER_KEY=$(hex 16)
CLOCKWORK_KEY=$CLOCKWORK_KEY
POSTGRES_PASSWORD=$(hex 16)
MONGO_PASSWORD=$(hex 16)
ACCOUNT_AES_KEY=$(hex 32)
ACCOUNT_UIDHMAC_KEY=$(hex 32)
ACCOUNT_GRPC_API_KEY=$(hex 16)
ACCOUNT_GRPC_API_KEY_API=$(hex 16)
FRIENDS_GRPC_API_KEY=$(hex 16)
YKW3_SERVER_AES_KEY=$(hex 32)
FRIENDS_SERVER_AES_KEY=$(hex 32)
ENV
# Blasters 2 on, if this checkout has its constants
if [ -n "$STANDALONE" ] || grep -qs '^COMPOSE_PROFILES=.*ykwb2' "$REPO/ykw3-stack/.env"; then
	cat >> "$FAKE/ykw3-stack/.env" <<ENV
COMPOSE_PROFILES=ykwb2
YKWB2_GAME_SERVER_ID=28A75F00
YKWB2_TITLE_IDS=00040000001C9400
YKWB2_SERVER_AES_KEY=$(hex 32)
ENV
fi

"$HERE/deploy.sh" --stage-only "$TMP/stage" "$FAKE"
docker build -q -t $NAME "$TMP/stage"
docker network create --subnet 172.31.254.0/24 $NET >/dev/null
b64() { base64 -w0 "$FAKE/ykw3-stack/$1"; }
docker run -d --name $NAME --privileged --network $NET --ip $IP --add-host "fly-global-services:$IP" \
	-v $NAME-data:/data \
	-e YKW_ENV_B64="$(b64 .env)" -e YKW_TLS_CRT_B64="$(b64 nginx/certs/server.crt)" \
	-e YKW_TLS_KEY_B64="$(b64 nginx/certs/server.key)" -e YKW_PUBLIC_IP=192.0.2.1 $NAME >/dev/null

wait_up() { # $1 = how many "stack up" lines to wait for
	local i
	for i in $(seq 180); do
		[ "$(docker logs $NAME 2>&1 | grep -c 'ykw: stack up')" -ge "$1" ] && return 0
		[ "$(docker inspect -f '{{.State.Running}}' $NAME)" = true ] || break
		sleep 5
	done
	docker logs --tail 60 $NAME >&2
	echo "FAIL: stack did not come up" >&2
	exit 1
}
wait_up 1
echo "ok: image built and stack came up"
sleep 15

web() { curl -sk --haproxy-protocol --haproxy-clientip 203.0.113.7 "$@"; }
status() { web -o /dev/null -w '%{http_code}' "$@"; }
register() { web -d "key=$1" "https://$IP:$PORT/clockwork/register"; } # makes a Clockwork account
nasc64() { printf '%s' "$1" | base64 -w0 | tr '+/=' '.\-*'; }
returncd() { # of a NASC answer
	local v; v="$(sed -n 's/.*returncd=\([^&]*\).*/\1/p' <<<"$1")"
	[ "$v" = null ] && { echo null; return; }
	printf '%s' "$v" | tr '.\-*' '+/=' | base64 -d
}
check() { # description, then the command that must succeed
	local what="$1"; shift
	"$@" || { echo "FAIL: $what" >&2; exit 1; }
	echo "ok: $what"
}
inner() { docker exec -w /stack/ykw3-stack $NAME docker compose --project-directory /stack/ykw3-stack -f /run/ykw/compose.json "$@"; }

account="$(register "$CLOCKWORK_KEY")"
pid="$(jq -r .pid <<<"$account")"
check "Clockwork registration over HTTPS with the PROXY protocol" test "$pid" -ge 1800000000
check "wrong key refused" test "$(status -d key=wrong "https://$IP:$PORT/clockwork/register")" = 403
check "the gate sees the client's address" grep -q "CLOCKWORK REGISTER pid $pid from 203.0.113.7" <<<"$(inner logs gate)"
login="$(web -d "titleid=$(nasc64 0004000000191000)&gameid=$(nasc64 00191000)&action=$(nasc64 LOGIN)&userid=$(nasc64 "$pid")&clockwork=$(nasc64 "$(jq -r .secret <<<"$account")")" "https://$IP:$PORT/ac")"
check "Clockwork login gets a game server" test "$(returncd "$login")" = 001
inner ps --format '{{.Service}} {{.State}}'
udp="$(docker exec $NAME netstat -lnu)"
check "UDP bound to the fly-global-services address" grep -q "$IP:60000" <<<"$udp"
check "UDP not bound on all addresses" test -z "$(grep -E '(0\.0\.0\.0|:::)600' <<<"$udp")"

if [ -n "$STANDALONE" ]; then
	check "no console registration endpoint" test "$(status -d pid=1 "https://$IP:$PORT/register")" = 404
	plain="$(web -d "titleid=$(nasc64 0004000000191000)&action=$(nasc64 LOGIN)" "https://$IP:$PORT/ac")"
	check "/ac tells consoles nothing" test "$(returncd "$plain")" = null
	# a blank console certificate: error 121 can only come from the local account server
	zerocert="$(head -c 272 /dev/zero | base64 -w0 | tr '+/=' '.\-*')" # the size of a 3DS certificate, no signature
	fake="fcdcert=$zerocert&$(for f in action:LOGIN csnum:CJM100000000 macadr:002709000000 titleid:0004013000003202 servertype:D1 gameid:00003200; do
		printf '%s=%s&' "${f%%:*}" "$(nasc64 "${f#*:}")"; done)"
	netac="$(web -d "$fake" "https://$IP:$PORT/net/ac")"
	check "/net/ac is answered by the local account server (bad certificate refused)" test "$(returncd "$netac")" = 121
	check "account API reaches the local account server" test "$(status "https://$IP:$PORT/v1/api/admin/time")" != 502
	check "friends server running" test "$(inner ps --format '{{.State}}' friends-server)" = running
	check "NAT check server answers with our address" python3 -I -c '
import socket, struct, sys
for port in (10025, 10125):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(3)
    s.sendto(struct.pack(">4I", 1, 0, 0, 0), (sys.argv[1], port))
    data, _ = s.recvfrom(64)
    kind, seen_port, ip, server = struct.unpack(">2I4s4s", data)
    assert (kind, seen_port, socket.inet_ntoa(server)) == (1, s.getsockname()[1], sys.argv[1]), data
    print("   port", port, "saw us as", socket.inet_ntoa(ip))
' "$IP"
fi

# Dump, damage, restore through a restart
inner exec -T postgres psql -U ykw3 -d ykw3 -qc 'CREATE TABLE flytest(x int); INSERT INTO flytest VALUES (42)'
docker exec $NAME sh -c 'cp /run/ykw/compose.json /stack/ykw3-stack/test-compose.json &&
	cd /stack/ykw3-stack && COMPOSE_FILE=/stack/ykw3-stack/test-compose.json fly/migrate.sh dump . /data/restore'
inner exec -T postgres psql -U ykw3 -d ykw3 -qc 'DROP TABLE flytest'
inner exec -T mongo sh -c 'mongosh --quiet -u ykw3 -p "$MONGO_PASSWORD" --authenticationDatabase ykw3 ykw3 --eval "db.nexaccounts.deleteMany({})"'
docker restart -t 60 $NAME >/dev/null
wait_up 2
check "Postgres restored" test "$(inner exec -T postgres psql -U ykw3 -d ykw3 -Atc 'SELECT x FROM flytest')" = 42
check "Mongo restored" test "$(inner exec -T mongo sh -c 'mongosh --quiet -u ykw3 -p "$MONGO_PASSWORD" --authenticationDatabase ykw3 ykw3 --eval "db.nexaccounts.countDocuments({pid: '"$pid"'})"')" = 1
sleep 15
check "server answers after the restart" test "$(register "$CLOCKWORK_KEY" | jq -r .pid)" -ge 1800000000
echo "all checks passed"
