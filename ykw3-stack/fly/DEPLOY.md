# Youmakai Network on Fly.io

One Fly Machine runs the whole compose stack (Docker-in-Docker). Images and databases live on one volume.

| File | What it does |
|---|---|
| `deploy.sh` | Stages the upload (no secrets, no game files), writes `fly.toml` from `.env`'s ports, sets the secrets, deploys |
| `Dockerfile`, `entrypoint.sh` | The Machine: dockerd, secrets to files, Fly-specific UDP and client-address changes, `compose up` |
| `migrate.sh` | Dumps the home server's databases; restores them on the Machine |
| `test-local.sh` | Runs the whole image on this PC with throwaway secrets |

## What Fly needs (handled by the scripts)

- Port `NASC_PORT` is raw TCP: the 3DS talks TLS to our nginx with our certificate. Fly only adds a PROXY protocol
  header, so nginx and the gate still see each console's address (per-IP rate limits depend on it).
- UDP needs a dedicated IPv4, and replies must leave from `fly-global-services`, so UDP ports are published there.
- Game servers announce `PUBLIC_IP`; the Machine overrides it with the dedicated IPv4.
- The Machine must never auto-stop, and there must be only one (`--ha=false`): the databases are on its volume.

## Status (2026-11-26)

`test-local.sh` passes on this (standalone) checkout: build, startup, Clockwork registration and login, client
address, UDP bind address, console login and account API reaching the local account server, friends server, NAT
check, dump and restore. The live stack passed the earlier, shorter version of the test. **Not yet tried on Fly or
with a real console.**

## Cost (approximate, per month)

shared-cpu-1x with 2 GB in `lax` about $15.23 (estimated from fly.io/pricing: $2.19 base + $6/GB extra RAM, x1.2 for
Los Angeles; `FLY_REGION=iad` would be about $12.69), dedicated IPv4 $2, 8 GB volume $1.20, so about $18.43, plus
outbound traffic at $0.02/GB.

## Deploy the standalone build

Port 443 and a hostname of 20 characters or fewer are required. `<name>.fly.dev` works if `<name>` is 12 characters
or fewer; otherwise use your own, e.g. a DuckDNS name pointed at the Fly address. A name other than the live one lets
both servers run side by side.

```sh
curl -L https://fly.io/install.sh | sh
fly auth login
fly apps create <name>
fly ips allocate-v4 -a <name>                    # dedicated; billed
cd .. && ./setup.sh <host>                       # new .env and certificate in this checkout
./fly/deploy.sh <name> <ipv4>
cd ../nimbus-ykw3 && python3 -I variants/make_custom_variant.py youmakai https://<host>/net/ac
```

Then copy `variants/youmakai/` to a console, pick Youmakai Network in Nimbus, reboot, go online in the Friends List
and play a match with a second console.

Accounts start empty. Live-server accounts belong to Pretendo friend codes, so there is nothing to migrate for
consoles.

## Move the live (pass-through) stack instead

```sh
./deploy.sh <name> <ipv4> ~/Projects/youmakai-network
```

It keeps its hostname, port and certificate, so consoles need no changes. It comes up with empty databases; to cut
over:

```sh
LIVE=~/Projects/youmakai-network/ykw3-stack
$LIVE/tools/install-watchdog.sh --remove         # it would restart what we stop
(cd $LIVE && docker compose stop nginx gate)     # no new logins while copying
./migrate.sh dump $LIVE ~/ykw-dump

fly ssh console -a <name> -C "mkdir -m 700 -p /data/restore"
for f in ~/ykw-dump/*.gz ~/ykw-dump/*.dump ~/ykw-dump/ready; do   # "ready" goes last
	fly ssh sftp put -a <name> "$f" "/data/restore/${f##*/}"
done
fly apps restart <name>
fly logs -a <name>                               # wait for "restore finished" and "stack up"
```

Then point `youmakai.duckdns.org` at the Fly IPv4 (and turn off anything that updates it with the home address),
test a login and a match, and once it works: `docker compose down` in `$LIVE` (keeps the volumes), delete
`~/ykw-dump`, and remove the router's port forwards. The restored copy stays in `/data/restored-*` on the Machine;
delete it too.

To go back: point DuckDNS home, `docker compose start` in `$LIVE`, reinstall the watchdog. Accounts made on Fly in
between are not copied back.

## Not covered yet

- No watchdog or off-site backup on Fly. Fly's volume snapshots are the only backup.
- Moving to Fly puts the account database (NEX passwords) and the keys on a third party's machines.
- Before a public launch: console serial numbers are stored as sent (hash them), account creation is limited only by
  the console certificate check, a malformed certificate leaves the account server's request hanging, and telling
  Pretendo you run their software (and meeting its AGPL license: publish your changes) is still to do.
- The eShop's account support (`/v1/api/`, service tokens) is wired up but untested on a console.
- The live stack passes other titles to `nasc.pretendo.cc`; whether Pretendo accepts that from a datacenter address is
  untested.
- The live gate rejects every Clockwork login (it decodes the game ID twice, then fails building the reply); both are
  fixed only in this checkout.
