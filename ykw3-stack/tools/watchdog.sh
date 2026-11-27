#!/usr/bin/env bash
# Youmakai Network watchdog. Run once a minute (tools/install-watchdog.sh sets up a systemd user timer).
#
# Checks the stack and the host, brings stopped services back, and raises an alert (desktop notification + a line in
# $STATE/alerts.log) when something is wrong. The same problem is only re-announced every few hours; when it clears
# a "resolved" line is written. `tools/watchdog.sh status` prints the current state.
#
# Never prints secrets: the register key is stripped from anything quoted from the logs.
set -uo pipefail

STACK="$(cd "$(dirname "$0")/.." && pwd)"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/youmakai-watchdog"
LOG="$STATE/alerts.log"
REPEAT_SECONDS=$((6 * 3600))   # re-announce an ongoing problem this often
FLOOD_PER_MIN=300              # nginx requests per minute that count as a flood
mkdir -p "$STATE/active"
cd "$STACK" || exit 1

now() { date '+%Y-%m-%d %H:%M:%S'; }
env_get() { grep -m1 "^$1=" .env 2>/dev/null | cut -d= -f2-; }
scrub() { sed -E 's/(key=)[^ &"]+/\1<redacted>/g'; }

notify() { # level title body
	local urgency=normal; [ "$1" = CRIT ] && urgency=critical
	DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}" \
		notify-send -a "Youmakai Network" -u "$urgency" -i dialog-warning "$2" "$3" 2>/dev/null || true
}

# alert LEVEL KEY MESSAGE: a condition that holds until resolve KEY is called
alert() {
	local level=$1 key=$2 msg=$3 f="$STATE/active/$2"
	if [ -f "$f" ] && [ $(( $(date +%s) - $(stat -c %Y "$f") )) -lt $REPEAT_SECONDS ]; then return; fi
	printf '%s\n' "$msg" > "$f"
	printf '%s [%s] %s\n' "$(now)" "$level" "$msg" >> "$LOG"
	notify "$level" "Youmakai Network: $level" "$msg"
}
resolve() {
	local f="$STATE/active/$1"
	[ -f "$f" ] || return
	printf '%s [OK] resolved: %s\n' "$(now)" "$(cat "$f")" >> "$LOG"
	rm -f "$f"
}
# event LEVEL MESSAGE: something that happened once (always logged)
event() {
	printf '%s [%s] %s\n' "$(now)" "$1" "$2" >> "$LOG"
	notify "$1" "Youmakai Network: $1" "$2"
}

if [ "${1:-}" = status ]; then
	echo "Stack: $STACK"; echo "Last run: $(cat "$STATE/last-run" 2>/dev/null || echo never)"
	echo "Active problems:"; ls "$STATE/active" | while read -r k; do echo "  - $(cat "$STATE/active/$k")"; done
	echo "Recent alerts:"; tail -n 15 "$LOG" 2>/dev/null | sed 's/^/  /'
	exit 0
fi

SINCE=$(cat "$STATE/last-run-epoch" 2>/dev/null || echo $(( $(date +%s) - 60 )))
date +%s > "$STATE/last-run-epoch"; now > "$STATE/last-run"

if ! docker info >/dev/null 2>&1; then
	alert CRIT docker "Docker is not running or not reachable: the whole server is down"
	exit 0
fi
resolve docker

# --- 1. services: running, healthy, not crash-looping, not OOM-killed; restart anything that stopped ---------------
SERVICES="mongo postgres account gate friends friends-server nncs ykw3 nginx"
case ",$(env_get COMPOSE_PROFILES)," in *,ykwb2,*) SERVICES="$SERVICES ykwb2" ;; esac
restart_needed=()
for s in $SERVICES; do
	id=$(docker compose ps -a -q "$s" 2>/dev/null | head -1)
	if [ -z "$id" ]; then alert CRIT "svc-$s" "Service $s has no container"; restart_needed+=("$s"); continue; fi
	IFS='|' read -r status health restarts oom exitcode < <(docker inspect -f \
		'{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.RestartCount}}|{{.State.OOMKilled}}|{{.State.ExitCode}}' "$id")
	if [ "$status" != running ]; then
		alert CRIT "svc-$s" "Service $s is $status (exit code $exitcode)"
		restart_needed+=("$s")
	elif [ "$health" = unhealthy ]; then
		alert CRIT "svc-$s" "Service $s is running but unhealthy"
	else
		resolve "svc-$s"
	fi
	[ "$oom" = true ] && alert WARN "oom-$s" "Service $s was killed for running out of memory"
	prev=$(cat "$STATE/restarts-$id" 2>/dev/null || echo "$restarts")
	echo "$restarts" > "$STATE/restarts-$id"
	if [ "$restarts" -gt "$prev" ]; then
		reason=$(docker logs --tail 5 "$id" 2>&1 | scrub | tr '\n' ' ' | cut -c1-300)
		event WARN "Service $s crashed and was restarted by Docker ($restarts restarts so far). Last output: $reason"
	fi
done
if [ ${#restart_needed[@]} -gt 0 ]; then
	if docker compose up -d --no-build "${restart_needed[@]}" >/dev/null 2>&1; then
		event INFO "Started again: ${restart_needed[*]}"
	else
		event CRIT "Could not start ${restart_needed[*]}: check 'docker compose logs' in $STACK"
	fi
fi

# --- 2. the login front door answers (GET /ac goes nginx -> gate and stops there) -----
port=$(env_get NASC_PORT); port=${port:-443}
code=$(curl -sk -m 10 -o /dev/null -w '%{http_code}' "https://127.0.0.1:$port/ac" || true)
if [ "$code" = 404 ]; then resolve https; else alert CRIT https "Logins are failing: the HTTPS front door answered ${code:-nothing} (expected 404 for this check)"; fi

# --- 3. log signals since the last run ---------------------------------------------------------------------------
logs() { docker compose logs --no-log-prefix --since "$SINCE" "$1" 2>/dev/null | scrub; }
gate=$(logs gate); nginx=$(logs nginx); mongo=$(logs mongo)

while read -r line; do [ -n "$line" ] && event INFO "New console registered: ${line#*REGISTER }"; done \
	< <(grep -E 'REGISTER pid|CLOCKWORK REGISTER pid' <<<"$gate" | sed -E 's/^[^ ]+ //')
while read -r line; do [ -n "$line" ] && event WARN "Refused: ${line#* }"; done \
	< <(grep -E 'REGISTER refused|CLOCKWORK login refused' <<<"$gate")
badkey=$(grep -cE '"POST /(clockwork/)?register[^"]*" 403' <<<"$nginx")
[ "$badkey" -gt 0 ] && event WARN "$badkey registration attempt(s) with a wrong key from: $(grep -E '"POST /(clockwork/)?register[^"]*" 403' <<<"$nginx" | awk '{print $1}' | sort -u | tr '\n' ' ')"
limited=$(grep -c '" 429 ' <<<"$nginx")
[ "$limited" -gt 0 ] && event WARN "$limited request(s) were rate limited (someone is hammering registration) from: $(grep '" 429 ' <<<"$nginx" | awk '{print $1}' | sort -u | tr '\n' ' ')"
authfail=$(grep -c '"Failed to authenticate"' <<<"$mongo")
[ "$authfail" -gt 0 ] && event CRIT "$authfail failed login(s) to the database from $(grep '"Failed to authenticate"' <<<"$mongo" | grep -o '"client":"[^"]*' | cut -d'"' -f4 | cut -d: -f1 | sort -u | tr '\n' ' ')(container IPs). Only the server's own services should talk to Mongo: something inside Docker has the wrong password, or is trying to get in"
requests=$(grep -c '" [0-9][0-9][0-9] ' <<<"$nginx")
minutes=$(( ( $(date +%s) - SINCE + 59 ) / 60 )); [ "$minutes" -lt 1 ] && minutes=1
if [ $(( requests / minutes )) -gt $FLOOD_PER_MIN ]; then
	alert WARN flood "Request flood: $requests HTTPS requests in $minutes min. Top sources: $(awk '{print $1}' <<<"$nginx" | sort | uniq -c | sort -rn | head -3 | awk '{printf "%s (%s) ", $2, $1}')"
else
	resolve flood
fi
for s in $SERVICES; do
	crash=$(logs "$s" | grep -m3 -iE 'panic:|fatal error|uncaught|unhandledpromiserejection|\[critical\]|segmentation fault' | tr '\n' ' ' | cut -c1-300)
	[ -n "$crash" ] && event CRIT "Service $s logged a crash: $crash"
done
gate_err=$(grep -m1 -E '^[^ ]+ error ' <<<"$gate" | cut -c1-200)
[ -n "$gate_err" ] && event WARN "Gate error: $gate_err"

# --- 4. security: secret files, configs, ports, foreign containers -----------------------------------------------
for f in .env nginx/certs/server.key; do
	perm=$(stat -c %a "$f" 2>/dev/null)
	if [ "$perm" = 600 ]; then resolve "perm-$f"; else alert CRIT "perm-$f" "$STACK/$f is readable by others (permissions $perm, should be 600)"; fi
done
if git -C "$STACK" diff --quiet HEAD -- nginx/nasc.conf mongo-init docker-compose.yml 2>/dev/null; then resolve configs
else alert WARN configs "Server config files differ from the committed version: $(git -C "$STACK" diff --name-only HEAD -- nginx/nasc.conf mongo-init docker-compose.yml | tr '\n' ' ')"; fi

# Ports open to the network (not loopback): the first run records a baseline, anything new afterwards is flagged.
# All listening TCP ports; UDP only below 32768, since higher UDP ports are mostly short-lived outgoing sockets (DNS etc.)
ports=$( { ss -H -tln 2>/dev/null | awk '{print "tcp "$4}'
	ss -H -uln 2>/dev/null | awk '{print "udp "$4}' | awk '{n=$2; sub(/.*:/, "", n); if (n+0 < 32768) print}'
	} | grep -vE ' (127\.|\[::1\]|::1|\[fe80)' | grep -vE '^udp .*:(68|546)$' | sed -E 's/ \*:/ 0.0.0.0:/' | sort -u)  # "*:port" and "0.0.0.0:port" are the same  # 68/546: DHCP lease renewals come and go
[ -f "$STATE/ports-baseline" ] || printf '%s\n' "$ports" > "$STATE/ports-baseline"
new_ports=$(comm -13 "$STATE/ports-baseline" <(printf '%s\n' "$ports") | tr '\n' ' ')
if [ -z "${new_ports// }" ]; then resolve ports; else alert WARN ports "New port(s) open on this PC since the watchdog was installed: $new_ports(if expected: rm $STATE/ports-baseline)"; fi

# Only this stack's containers may sit on its private networks
foreign=$(for net in ykw3_back ykw3_front; do docker network inspect -f '{{range .Containers}}{{.Name}} {{end}}' "$net" 2>/dev/null; done \
	| tr ' ' '\n' | grep -v '^$' | grep -v '^ykw3-' | sort -u | tr '\n' ' ')
if [ -z "${foreign// }" ]; then resolve foreign; else alert CRIT foreign "Unknown container(s) attached to the server's private networks: $foreign"; fi

# --- 5. host: disk space, public address -------------------------------------------------------------------------
used=$(df --output=pcent / | tail -1 | tr -dc 0-9)
if [ "$used" -lt 90 ]; then resolve disk; else alert WARN disk "Disk is ${used}% full"; fi

# Every 15 minutes: the public IP still matches .env (consoles are sent to PUBLIC_IP) and DuckDNS
if [ $(( $(date +%s) / 60 % 15 )) -eq 0 ]; then
	public=$(curl -s -m 10 https://api.ipify.org || true)
	want=$(env_get PUBLIC_IP); host=$(env_get PUBLIC_HOST)
	dns=$(getent ahostsv4 "$host" 2>/dev/null | awk 'NR==1{print $1}')
	if [ -z "$public" ]; then alert WARN internet "This PC can't reach the internet"
	else
		resolve internet
		if [ "$public" = "$want" ]; then resolve ip; else alert CRIT ip "Your public IP changed to $public but PUBLIC_IP in .env is $want: game connections will fail. Update .env and run docker compose up -d"; fi
		if [ "$dns" = "$public" ]; then resolve dns; else alert CRIT dns "$host points to ${dns:-nothing}, not your public IP $public: consoles can't log in. Update DuckDNS"; fi
	fi
fi

touch "$STATE/heartbeat"
