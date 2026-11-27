#!/usr/bin/env bash
# Installs tools/watchdog.sh as a systemd user timer that runs every minute, and turns on "linger" so it keeps
# running while you're logged out. Alerts: desktop notifications and ~/.local/state/youmakai-watchdog/alerts.log.
#   ./tools/install-watchdog.sh            install / update
#   ./tools/install-watchdog.sh --remove   uninstall
set -euo pipefail
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
SCRIPT="$(cd "$(dirname "$0")" && pwd)/watchdog.sh"

if [ "${1:-}" = --remove ]; then
	systemctl --user disable --now youmakai-watchdog.timer 2>/dev/null || true
	rm -f "$UNITS/youmakai-watchdog.service" "$UNITS/youmakai-watchdog.timer"
	systemctl --user daemon-reload
	echo "watchdog removed"
	exit 0
fi

mkdir -p "$UNITS"
cat > "$UNITS/youmakai-watchdog.service" <<EOF
[Unit]
Description=Youmakai Network watchdog

[Service]
Type=oneshot
ExecStart=$SCRIPT
TimeoutStartSec=120
EOF
cat > "$UNITS/youmakai-watchdog.timer" <<EOF
[Unit]
Description=Run the Youmakai Network watchdog every minute

[Timer]
OnCalendar=*-*-* *:*:00
AccuracySec=5s
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl --user daemon-reload
systemctl --user enable --now youmakai-watchdog.timer
loginctl enable-linger "$USER" 2>/dev/null && echo "linger on: the watchdog also runs while you're logged out" \
	|| echo "could not turn on linger: the watchdog only runs while you're logged in (sudo loginctl enable-linger $USER)"
systemctl --user list-timers youmakai-watchdog.timer --no-pager
