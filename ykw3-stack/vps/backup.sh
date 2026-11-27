#!/usr/bin/env bash
# Copies the server's databases to this PC (the host keeps no backups). Runs on your PC.
#
#   backup.sh <server IPv4> [out dir]      default: ~/youmakai-backups/<date and time>
#
# A backup holds every console's NEX password: keep it private. SSH_PORT if not 22.
set -euo pipefail

IP="${1:?usage: backup.sh <server IPv4> [out dir]}"
umask 077
OUT="${2:-$HOME/youmakai-backups/$(date +%Y%m%d-%H%M%S)}"
SSH=(ssh -p "${SSH_PORT:-22}" -o BatchMode=yes -o ConnectTimeout=15)
STACK=/opt/youmakai/ykw3-stack
TMP=/root/youmakai-dump

trap '"${SSH[@]}" "root@$IP" "rm -rf $TMP"' EXIT
"${SSH[@]}" "root@$IP" "rm -rf $TMP && bash $STACK/fly/migrate.sh dump $STACK $TMP >/dev/null"
mkdir -p "$OUT"
rsync -rt -e "${SSH[*]}" "root@$IP:$TMP/" "$OUT/"
[ -f "$OUT/ready" ] && [ -s "$OUT/mongo.archive.gz" ] || { echo "backup: incomplete copy in $OUT" >&2; exit 1; }
echo "backup saved in $OUT"
