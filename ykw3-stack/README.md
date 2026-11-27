# ykw3-stack

The standalone Youmakai Network: Yo-kai Watch 3 and Yo-kai Watch Blasters 2 online, with its own accounts, friends
server and NAT check. No request is passed on to any other network.

```
3DS ──https──▶ nginx :443 ──▶ gate ──▶ account ── gRPC ──▶ ykw3  :60000-60001/udp
                                                     │      ykwb2 :60002-60003/udp
3DS ──udp──▶ friends-server :60010-60011             └──▶ friends (game servers' friend lists)
3DS ──udp──▶ nncs :10025, 10125
```

| Service | What it is |
|---|---|
| `account` | [PretendoNetwork/account](https://github.com/PretendoNetwork/account) (`vendor/account` + `patches/`), running locally: console serial numbers are stored only as keyed hashes, and bad login requests are answered instead of left hanging |
| `gate` | Front door. `/net/ac` (console logins) and `/v1/api/` (console accounts) go to `account`; Clockwork (PC) registers on `/clockwork/register` and logs in on `/ac`. Registers each game in `GATE_GAMES` with the account server |
| `friends-server` | [PretendoNetwork/friends](https://github.com/PretendoNetwork/friends) (`vendor/friends` + `patches/`): consoles sign in to it before any game goes online |
| `friends` | Stub friends gRPC for the game servers: everyone registered counts as everyone's friend |
| `nncs` | NAT check server (`nncs/`), host networking |
| `ykw3` | Yo-kai Watch 3 game server, `../yo-kai-watch-3` |
| `ykwb2` | Yo-kai Watch Blasters 2 game server, `../yo-kai-watch-blasters-2` (with `COMPOSE_PROFILES=ykwb2`) |
| `nginx` | TLS 1.0-1.2 with a self-signed cert (the 3DS SSL patch skips CA checks) |
| `mongo`, `postgres` | Databases. Mongo requires a password (`MONGO_PASSWORD`, set by `mongo-init/start.sh` on every start). `postgres-init` creates one Postgres database per server, then exits |

The source of the server is published at <https://github.com/watchmakerers/youmakai-server-source>, and the server
links to it from its front page. Update that copy when the server changes.

### Accounts

A console's account is created on its first friends login, after the account server has checked the console's
certificate, so only real consoles get one. There is no register key and no app to run.

### Clockwork (PC)

Clockwork is a PC port of the 3DS games with no console certificate. Players register from the launcher
(`POST /clockwork/register` with `CLOCKWORK_KEY` in the body), get a PID in the 1800000000+ range, a NEX password and
a secret, and log in through `/ac` with the secret. Clockwork accounts can only play the games hosted here, and a
real console can never log into one. The key is public (it ships inside Clockwork); registrations are capped per
address and per day (`CLOCKWORK_DAILY`). `./setup.sh` prints the server address, **server key** and Clockwork key.
Keep `nginx/certs/server.key` safe: a new one means every Clockwork player needs the new server key.

## Setup

On a VPS see [`vps/DEPLOY.md`](vps/DEPLOY.md); for Fly.io see [`fly/DEPLOY.md`](fly/DEPLOY.md). Elsewhere:

1. Install Docker with buildx and start it.
2. Pick a hostname of **20 characters or fewer** that points at the server.
3. `./setup.sh <host>`. This writes `.env` (random secrets) and `nginx/certs/`. Check `PUBLIC_IP` in `.env`.
4. Open to the internet: **443/tcp**, and **udp** 60000-60003 (games), 60010-60011 (friends), 10025, 10125 and
   10225 (NAT check).
5. `docker compose up -d --build`

## Each player

1. Make the patch set for your server: `cd ../nimbus-ykw3` and
   `python3 -I variants/make_custom_variant.py youmakai https://<host>/net/ac`.
2. Put Nimbus and that `variants/youmakai/` folder on the SD card, pick Youmakai Network and reboot.
3. Open the Friends List and go online once, then play.

## Games

Each game is a block of `<PREFIX>_*` settings in `.env` (`GAME_SERVER_ID`, `TITLE_IDS`, `AUTH_PORT`, `SECURE_PORT`, `SERVER_AES_KEY`),
listed in the gate's `GATE_GAMES` in `docker-compose.yml`. A game with no game server ID or title IDs is off: the gate removes
its server entry.

The game server also needs the access key and NEX version in its repo's `globals/game.go`, read from the game's `code.bin`
with that repo's `tools/find_nex_constants.py`.

- **Yo-kai Watch 3** (`YKW3_*`): on.
- **Yo-kai Watch Blasters 2** (`YKWB2_*`): on, with `COMPOSE_PROFILES=ykwb2` (`setup.sh` fills in its settings).

If a game's server ID is wrong, the account server answers with error 152 and `docker compose logs gate` shows the
`gameid=` the console actually sent.

## Watchdog

`./tools/install-watchdog.sh` runs `tools/watchdog.sh` every minute (systemd user timer, also while logged out). It:

- starts any service that stopped and reports crashes, crash loops, out-of-memory kills and unhealthy services
- checks that logins answer over HTTPS
- reports new Clockwork registrations, wrong-key attempts, rate limiting, failed database logins, request floods and
  crash messages in any service's log
- flags `.env` or the TLS key becoming readable by others, changed server configs, new open ports on the PC, unknown
  containers on the server's networks, a full disk, and a public IP or DuckDNS address that no longer matches `.env`

Alerts appear as desktop notifications and in `~/.local/state/youmakai-watchdog/alerts.log`;
`tools/watchdog.sh status` shows the current state. `./tools/install-watchdog.sh --remove` uninstalls it.

## Notes

- Only nginx, the game servers, the friends server and the NAT check face the internet. nginx sits on its own Docker
  network (`front`) with just the gate: it can't reach Mongo, Postgres or the account server. Mongo holds every
  account's NEX password, so keep `.env`, Mongo backups and `docker` group membership to yourself.
- Online play between consoles is peer-to-peer: friends with strict NAT (e.g. CGNAT) may fail to match. With one
  public address the NAT check can't tell every router type apart (set `NNCS_ALT_IP` if the host has a second one).
- `.env` and `nginx/certs/server.key` are secrets. Don't commit them.
