# Youmakai Network on a VPS (RackNerd)

The server runs from the same compose file as at home. Fly-specific files (`../fly/`) aren't used, except
`migrate.sh` for database dumps.

| File | Runs on | What it does |
|---|---|---|
| `deploy.sh` | your PC | Prepares the server, copies the stack and secrets over SSH, builds, starts, checks. Also updates it |
| `bootstrap.sh` | server (by `deploy.sh`) | AVX check, Docker, swap, security updates, key-only SSH, firewall, a boot service that restarts the friends and game servers once Postgres is up |
| `backup.sh` | your PC | Copies the databases from the server |

Tested on a local Ubuntu 24.04 VM: first deploy, redeploy, key-only SSH, Clockwork sign-up and login, backup and
restore, reboot. Not yet tested with a console.

## Order

RackNerd 2.5 GB KVM VPS, $27.98/year on 2026-11-27 (<https://www.racknerd.com/BlackFriday/>): 2 vCPU, 30 GB, 6 TB.
Their terms give no refunds by default, so ask first: is AVX exposed (the database needs it), and is a small game
server in Docker (TCP 443 and some UDP ports) fine. Choose Ubuntu 24.04 and a US location.

## First deploy

```sh
ssh-copy-id root@<ip>             # asks for the emailed root password once
cd .. && ./setup.sh <host>        # .env and certificate in this checkout; hostname of 20 characters or fewer
./vps/deploy.sh <ip>
cd ../nimbus-ykw3 && python3 -I variants/make_custom_variant.py youmakai https://<host>/net/ac
```

Point `<host>` (e.g. a DuckDNS name) at `<ip>`. A name other than the live one lets both servers run side by side.
Copy `variants/youmakai/` to a console, pick Youmakai Network in Nimbus, reboot, go online in the Friends List and
play a match with a second console.

Keep `.env` and `nginx/certs/server.key` from this checkout: they are the server's keys. Losing them means new patch
settings for Clockwork players and unreadable accounts.

## Afterwards

- **Update:** change the code here, run `./vps/deploy.sh <ip>` again. Databases stay.
- **Back up:** `./vps/backup.sh <ip>`, now and then; the host makes no backups.
- **Restore** (onto a new server, after deploying to it with the same `.env`):
  ```sh
  rsync -rt <backup dir>/ root@<ip>:/root/restore/
  ssh root@<ip> 'cd /opt/youmakai/ykw3-stack && docker compose stop nginx gate account &&
  	bash fly/migrate.sh restore /root/restore docker-compose.yml && docker compose up -d && rm -rf /root/restore'
  ```
- **Logs:** `ssh root@<ip> 'cd /opt/youmakai/ykw3-stack && docker compose logs --tail 100'`
- Security updates for the system install themselves and restart it at 10:00 UTC when needed. Docker's own updates
  don't: run `apt update && apt upgrade` on the server now and then.

## Not covered yet

- No watchdog or alerts on the server.
- The account database (NEX passwords) and keys sit on the host's machines.
- Account creation by consoles is limited only by the console certificate check.
- The account and friends servers are AGPL software: keep the published source up to date with what the server runs,
  and tell Pretendo you run their software.
