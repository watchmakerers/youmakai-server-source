# Youmakai Network server

The source of the server behind Youmakai Network, a self-hosted online network for Yo-kai Watch 3 and Yo-kai Watch
Blasters 2. It connects to no other network. It runs on open-source software from
[Pretendo Network](https://github.com/PretendoNetwork).

| Folder | What it is |
|---|---|
| [`ykw3-stack/`](ykw3-stack) | The Docker Compose stack: front door, account and friends servers, NAT check, nginx and databases. Start here to host it |
| [`yo-kai-watch-3/`](yo-kai-watch-3) | Yo-kai Watch 3 game server (Go, based on Pretendo's yo-kai-watch-2) |
| [`yo-kai-watch-blasters-2/`](yo-kai-watch-blasters-2) | Yo-kai Watch Blasters 2 game server (Go) |

## Changes to Pretendo's software

The account and friends servers aren't copied here. `ykw3-stack/setup.sh` fetches each from Pretendo at a fixed commit
and applies our changes from [`ykw3-stack/patches/`](ykw3-stack/patches), which is exactly what the server runs.

Where the docs mention `nimbus-ykw3` (the 3DS account switcher and its patch tool), that is a separate program and
isn't part of this server source.

## License

AGPL-3.0 (see `LICENSE`, and the `LICENSE` file in each game server folder).

## Credits

[Pretendo Network](https://github.com/PretendoNetwork) for the account server, friends server, NEX libraries and the
Yo-kai Watch servers these are based on. Everyone credited in each folder's README.
