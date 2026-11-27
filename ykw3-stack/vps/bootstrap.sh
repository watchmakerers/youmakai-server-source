#!/usr/bin/env bash
# Prepares a fresh Ubuntu or Debian VPS for the stack. Runs on the server as root (deploy.sh copies and runs it);
# safe to run again.
#
#   bootstrap.sh <HTTPS port> <UDP port>...
#
# Installs Docker, adds swap, turns on automatic security updates, makes SSH key-only and closes every other port.
set -euo pipefail
die() { echo "bootstrap: $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "run as root"
[ $# -ge 2 ] || die "usage: bootstrap.sh <HTTPS port> <UDP port>..."
for p in "$@"; do [[ "$p" =~ ^[0-9]+$ ]] || die "$p is not a port"; done
HTTPS_PORT=$1
shift

. /etc/os-release
case "$ID" in ubuntu | debian) ;; *) die "needs Ubuntu or Debian, this is $ID" ;; esac
# MongoDB 5 and newer don't start on x86 without AVX, and some virtual servers hide it
if [ "$(uname -m)" = x86_64 ] && ! grep -qw avx /proc/cpuinfo; then
	die "this server's processor doesn't show AVX, which the database needs: ask the host to enable it"
fi

export DEBIAN_FRONTEND=noninteractive
apt() { apt-get -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confold "$@"; } # a new server may be updating itself
apt update -q
apt upgrade -yq
apt install -yq ca-certificates curl rsync ufw unattended-upgrades

# Docker and Compose from Docker's own package repository
if ! docker compose version >/dev/null 2>&1; then
	install -m 755 -d /etc/apt/keyrings
	curl -fsSL "https://download.docker.com/linux/$ID/gpg" -o /etc/apt/keyrings/docker.asc
	chmod 644 /etc/apt/keyrings/docker.asc
	echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/$ID $VERSION_CODENAME stable" \
		> /etc/apt/sources.list.d/docker.list
	apt update -q
	apt install -yq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
systemctl enable --now docker >/dev/null 2>&1

# When Docker starts the containers itself (a reboot, a Docker update) it ignores the compose file's start order:
# the friends and game servers come up before Postgres does, fail to set up their tables and stay that way. This
# restarts them once Postgres is healthy.
cat > /usr/local/sbin/youmakai-after-boot <<'EOF'
#!/bin/sh
set -e
cd /opt/youmakai/ykw3-stack 2>/dev/null || exit 0 # nothing deployed yet
docker compose up -d --no-build --wait postgres mongo
docker compose restart $(docker compose config --services | grep -xE 'friends-server|ykw3|ykwb2')
EOF
chmod 755 /usr/local/sbin/youmakai-after-boot
cat > /etc/systemd/system/youmakai-after-boot.service <<'EOF'
[Unit]
Description=Restart the Youmakai servers once their database is up
After=docker.service
PartOf=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/youmakai-after-boot
Restart=on-failure
RestartSec=20

[Install]
WantedBy=docker.service
EOF
systemctl daemon-reload
systemctl enable youmakai-after-boot.service >/dev/null 2>&1

if [ -z "$(swapon --noheadings)" ]; then
	[ -f /swapfile ] || { fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap -q /swapfile; }
	if swapon /swapfile; then
		grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
	else
		echo "bootstrap: this server doesn't allow swap; going on without it" >&2
	fi
fi

# Security updates install themselves; a restart they need happens at 10:00 UTC (the containers come back on boot)
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
cat > /etc/apt/apt.conf.d/52youmakai <<'EOF'
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "10:00";
EOF

# Key-only SSH, but only once a key is in place so nobody gets locked out. sshd keeps the first value it reads,
# so this file has to sort before the ones the host's image ships.
grep -qsE '^(ssh|ecdsa|sk)-' /root/.ssh/authorized_keys ||
	die "no SSH key in /root/.ssh/authorized_keys; add yours first (ssh-copy-id), then run this again"
cat > /etc/ssh/sshd_config.d/00-youmakai.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
EOF
mkdir -p /run/sshd
sshd -t || { rm /etc/ssh/sshd_config.d/00-youmakai.conf; die "sshd rejects the new settings"; }
# (read it all first: with pipefail, "sshd -T | grep -q" fails at random when grep stops reading early)
effective="$(sshd -T)"
grep -qx 'passwordauthentication no' <<<"$effective" || die "password login is still on; check /etc/ssh/sshd_config"
systemctl try-reload-or-restart ssh

# Firewall. Ports that Docker publishes get through regardless of it (the compose file publishes only the web and game
# ports); it covers SSH, the NAT check server (host networking) and anything else that starts listening.
SSH_PORTS="$(sshd -T | awk '$1 == "port" { print $2 }')"
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
for p in $SSH_PORTS; do ufw allow "$p/tcp" >/dev/null; done
ufw allow "$HTTPS_PORT/tcp" >/dev/null
for p in "$@"; do ufw allow "$p/udp" >/dev/null; done
ufw --force enable >/dev/null

echo "bootstrap: done"
