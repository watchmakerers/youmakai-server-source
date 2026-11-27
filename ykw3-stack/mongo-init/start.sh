#!/bin/sh
# Starts Mongo as a single-node replica set with authentication on. Runs as the image's mongodb user (see
# docker-compose.yml).
#
# Replica set: the account server creates accounts inside transactions, which Mongo only allows on a replica set.
# The set has one member, "localhost:27017"; clients connect with directConnection=true, so that name never matters
# outside this container.
#
# Users: the image's own MONGO_INITDB_* setup only runs on an empty volume, so it can't add users to an existing
# install. Instead, every start first brings mongod up privately (no auth, localhost only: nothing else can connect),
# makes sure the replica set is initiated and the app user exists with the password from .env, shuts it down, then
# starts it for real with auth. Changing MONGO_PASSWORD in .env and restarting is enough to change the password.
set -eu

: "${MONGO_PASSWORD:?MONGO_PASSWORD must be set (run ./setup.sh)}"

# Replica set members authenticate to each other with a key file; it lives in the data volume and is made once
KEYFILE=/data/db/.replica-set-key
if [ ! -s "$KEYFILE" ]; then
	head -c 756 /dev/urandom | base64 | tr -d '\n' > "$KEYFILE"
fi
chmod 400 "$KEYFILE"

mongod --dbpath /data/db --replSet rs0 --bind_ip 127.0.0.1 --port 27017 --fork --logpath /tmp/mongo-setup.log >/dev/null
mongosh --quiet /mongo-init/users.js
mongod --dbpath /data/db --shutdown >/dev/null

exec mongod --replSet rs0 --keyFile "$KEYFILE" --bind_ip_all
