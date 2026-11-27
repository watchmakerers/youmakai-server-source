#!/usr/bin/env bash
# One-time setup: writes .env with random secrets and makes the self-signed HTTPS certificate.
# Usage: ./setup.sh <public hostname> [external HTTPS port, default 443]
set -euo pipefail
cd "$(dirname "$0")"
# The two Pretendo servers, each at the commit our changes (patches/) were made for
vendor() { # name, commit, patch
	[ -d "vendor/$1" ] && return
	git init -q "vendor/$1"
	git -C "vendor/$1" fetch -q --depth 1 "https://github.com/PretendoNetwork/$1" "$2"
	git -C "vendor/$1" -c advice.detachedHead=false checkout -q FETCH_HEAD
	git -C "vendor/$1" apply "../../patches/$3"
}
vendor account 8f3036c5bc432d2131dc7a168f4ca8b7b3bce111 account-youmakai.patch
vendor friends fd9768516cc8c840154d024a4c7d4e1a77aaeef2 friends-optional-mii-key.patch
HOST="${1:?usage: ./setup.sh <public hostname or IP> [external HTTPS port, default 443]}"
PORT="${2:-443}"
HOSTPORT="$HOST"; [ "$PORT" = 443 ] || HOSTPORT="$HOST:$PORT"

if [ ! -f .env ]; then
	hex() { openssl rand -hex "$1"; }
	cat > .env <<ENV
# Public IPv4 address consoles connect to for the game servers
PUBLIC_IP=$(curl -fsS https://api.ipify.org || echo CHANGE_ME)
# Hostname baked into the 3DS patch set
PUBLIC_HOST=${HOST}
# External TCP port that reaches nginx (logins)
NASC_PORT=${PORT}

YKW3_AUTH_PORT=60000
YKW3_SECURE_PORT=60001
# Yo-kai Watch 3: Sushi (JP), shared by all regions
YKW3_GAME_SERVER_ID=00191000
# USA, EUR and the other regional YW3 releases (from Pretendo's BOSS title list)
YKW3_TITLE_IDS=00040000001D6700,00040000001D6800,00040000001D6900,00040000001D6A00,00040000001D6B00,00040000001D6C00,0004000000191000,0004000000191100

POSTGRES_PASSWORD=$(hex 16)
ACCOUNT_AES_KEY=$(hex 32)
ACCOUNT_UIDHMAC_KEY=$(hex 32)
ACCOUNT_GRPC_API_KEY=$(hex 16)
ACCOUNT_GRPC_API_KEY_API=$(hex 16)
FRIENDS_GRPC_API_KEY=$(hex 16)
YKW3_SERVER_AES_KEY=$(hex 32)
ENV
	chmod 600 .env
	echo "wrote .env"
fi

# Settings added after the first release: appended to an existing .env if missing
add_env() { grep -q "^$1=" .env || { printf '%s\n' "$1=$2" >> .env; echo "added $1 to .env"; }; }
if ! grep -q '^YKWB2_AUTH_PORT=' .env; then
	printf '\n# Yo-kai Watch Blasters 2 (JP only); its game server runs with COMPOSE_PROFILES=ykwb2\n' >> .env
fi
add_env COMPOSE_PROFILES ykwb2
add_env YKWB2_AUTH_PORT 60002
add_env YKWB2_SECURE_PORT 60003
add_env YKWB2_GAME_SERVER_ID 28A75F00
add_env YKWB2_TITLE_IDS 00040000001C9400,00040000001C9C00
add_env YKWB2_SERVER_AES_KEY "$(openssl rand -hex 32)"
add_env MONGO_PASSWORD "$(openssl rand -hex 16)"
add_env FRIENDS_AUTH_PORT 60010
add_env FRIENDS_SECURE_PORT 60011
add_env FRIENDS_SERVER_AES_KEY "$(openssl rand -hex 32)"
# service tokens for the homebrew eShop (its server doesn't check them; the key only has to exist)
add_env ESHOP_SERVER_AES_KEY "$(openssl rand -hex 32)"
# public: built into Clockwork; it can only make new Clockwork accounts
add_env CLOCKWORK_KEY "$(openssl rand -hex 16)"

mkdir -p nginx/certs
if [ ! -f nginx/certs/server.crt ]; then
	SAN="DNS:${HOST}"
	[[ "$HOST" =~ ^[0-9.]+$ ]] && SAN="IP:${HOST}"
	openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
		-keyout nginx/certs/server.key -out nginx/certs/server.crt \
		-subj "/CN=${HOST}" -addext "subjectAltName=${SAN}" 2>/dev/null
	chmod 600 nginx/certs/server.key
	echo "made nginx/certs/server.crt for ${HOST}"
fi

URL="https://${HOSTPORT}/net/ac"
echo
echo "3DS patch set (run in ../nimbus-ykw3):"
echo "  python3 -I variants/make_custom_variant.py youmakai ${URL}"
[ "$PORT" = 443 ] && [ ${#HOST} -le 20 ] || echo "!! the patch set needs port 443 and a hostname of 20 characters or fewer"
# What Clockwork players enter as the server key: the SHA-256 of the certificate's public key. It stays
# the same as long as nginx/certs/server.key does (making a new key means every player needs the new one).
KEY=$(openssl x509 -in nginx/certs/server.crt -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64)
echo "Clockwork: server https://${HOSTPORT}, server key sha256//${KEY}, Clockwork key $(grep ^CLOCKWORK_KEY .env | cut -d= -f2)"
