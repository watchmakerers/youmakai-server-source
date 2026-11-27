# Yo-kai Watch Blasters 2 (3DS) replacement server
Includes both the authentication and secure servers

Based on [yo-kai-watch-3](../yo-kai-watch-3), which comes from [yo-kai-watch-2](https://github.com/PretendoNetwork/yo-kai-watch-2). Matchmaking follows [yo-kai-watch-blasters](https://github.com/PretendoNetwork/yo-kai-watch-blasters).

## Game constants
`globals/game.go` holds the access key, game server ID and NEX version, read from the game's `code.bin`. Blasters 2 is JP only (*Yo-kai Watch Busters 2*, Sword and Magnum versions).
`tools/find_nex_constants.py` finds them in a decompressed `code.bin`. On the 3DS, NEX stores its strings as UTF-16, so the access key only shows up in the UTF-16 search.

## Compiling

### Setup
Install [Go](https://go.dev/doc/install) and [git](https://git-scm.com/downloads), then clone and enter the repository

```bash
$ git clone https://github.com/PretendoNetwork/yo-kai-watch-blasters-2
$ cd yo-kai-watch-blasters-2
```

### Compiling using `go`
To compile using Go, `go get` the required modules and then `go build` to your desired location. You may also want to tidy the go modules, though this is optional

```bash
$ go get
$ go mod tidy
$ go build -o build/yo-kai-watch-blasters-2
```

The server is now built to `build/yo-kai-watch-blasters-2`

When compiling with only Go, the authentication servers build string is not automatically set. This should not cause any issues with gameplay, but it means that the server build will not be visible in any packet dumps or logs a title may produce

To compile the servers with the authentication server build string, add `-ldflags "-X 'main.serverBuildString=BUILD_STRING_HERE'"` to the build command, or use `make` to compile the server

### Compiling using `make`
Compiling using `make` will read the local `.git` directory to create a dynamic authentication server build string, based on your repositories remote origin and current commit. It will also use the current folders name as the executables name

Install `make` onto your system (this varies by OS), and run `make` while inside the repository

```bash
$ make
```

The server is now built to `build/yo-kai-watch-blasters-2` with the authentication server build string already set

## Configuration
All configuration options are handled via environment variables

`.env` files are supported

| Name                                | Description                                                                                                         | Required                                      |
|-------------------------------------|---------------------------------------------------------------------------------------------------------------------|-----------------------------------------------|
| `PN_YKWB2_POSTGRES_URI`               | Fully qualified URI to your Postgres server (Example `postgres://username:password@localhost/YKW3?sslmode=disable`)  | Yes                                           |
| `PN_YKWB2_AUTHENTICATION_SERVER_PORT` | Port for the authentication server                                                                                  | Yes                                           |
| `PN_YKWB2_SECURE_SERVER_HOST`         | Host name for the secure server (should point to the same address as the authentication server)                     | Yes                                           |
| `PN_YKWB2_SECURE_SERVER_PORT`         | Port for the secure server                                                                                          | Yes                                           |
| `PN_YKWB2_ACCOUNT_GRPC_HOST`          | Host name for your account server gRPC service                                                                      | Yes                                           |
| `PN_YKWB2_ACCOUNT_GRPC_PORT`          | Port for your account server gRPC service                                                                           | Yes                                           |
| `PN_YKWB2_ACCOUNT_GRPC_API_KEY`       | API key for your account server gRPC service                                                                        | No (Assumed to be an open gRPC API)           |
| `PN_YKWB2_FRIENDS_GRPC_HOST`          | Host name for your friends server gRPC service                                                                      | Yes                                           |
| `PN_YKWB2_FRIENDS_GRPC_PORT`          | Port for your friends server gRPC service                                                                           | Yes                                           |
| `PN_YKWB2_FRIENDS_GRPC_API_KEY`       | API key for your friends server gRPC service                                                                        | No (Assumed to be an open gRPC API)           |
| `PN_YKWB2_HEALTH_CHECK_PORT`          | Port for the UDP health check                                                                                       | No                                            |
