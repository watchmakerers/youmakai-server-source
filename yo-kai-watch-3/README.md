# Yo-kai Watch 3 (3DS) replacement server
Includes both the authentication and secure servers

Based on [yo-kai-watch-2](https://github.com/PretendoNetwork/yo-kai-watch-2).

## Game constants
`globals/game.go` holds the values read from the US release's `code.bin`: access key `d9ca7b02`, game server ID `00191000` (Yo-kai Watch 3: Sushi, shared by all regions) and NEX 3.10.0.
`tools/find_nex_constants.py` finds them again in a decompressed `code.bin`. On the 3DS, NEX stores its strings as UTF-16, so the access key only shows up in the UTF-16 search.

## Compiling

### Setup
Install [Go](https://go.dev/doc/install) and [git](https://git-scm.com/downloads), then clone and enter the repository

```bash
$ git clone https://github.com/PretendoNetwork/yo-kai-watch-3
$ cd yo-kai-watch-3
```

### Compiling using `go`
To compile using Go, `go get` the required modules and then `go build` to your desired location. You may also want to tidy the go modules, though this is optional

```bash
$ go get
$ go mod tidy
$ go build -o build/yo-kai-watch-3
```

The server is now built to `build/yo-kai-watch-3`

When compiling with only Go, the authentication servers build string is not automatically set. This should not cause any issues with gameplay, but it means that the server build will not be visible in any packet dumps or logs a title may produce

To compile the servers with the authentication server build string, add `-ldflags "-X 'main.serverBuildString=BUILD_STRING_HERE'"` to the build command, or use `make` to compile the server

### Compiling using `make`
Compiling using `make` will read the local `.git` directory to create a dynamic authentication server build string, based on your repositories remote origin and current commit. It will also use the current folders name as the executables name

Install `make` onto your system (this varies by OS), and run `make` while inside the repository

```bash
$ make
```

The server is now built to `build/yo-kai-watch-3` with the authentication server build string already set

## Configuration
All configuration options are handled via environment variables

`.env` files are supported

| Name                                | Description                                                                                                         | Required                                      |
|-------------------------------------|---------------------------------------------------------------------------------------------------------------------|-----------------------------------------------|
| `PN_YKW3_POSTGRES_URI`               | Fully qualified URI to your Postgres server (Example `postgres://username:password@localhost/YKW3?sslmode=disable`)  | Yes                                           |
| `PN_YKW3_AUTHENTICATION_SERVER_PORT` | Port for the authentication server                                                                                  | Yes                                           |
| `PN_YKW3_SECURE_SERVER_HOST`         | Host name for the secure server (should point to the same address as the authentication server)                     | Yes                                           |
| `PN_YKW3_SECURE_SERVER_PORT`         | Port for the secure server                                                                                          | Yes                                           |
| `PN_YKW3_ACCOUNT_GRPC_HOST`          | Host name for your account server gRPC service                                                                      | Yes                                           |
| `PN_YKW3_ACCOUNT_GRPC_PORT`          | Port for your account server gRPC service                                                                           | Yes                                           |
| `PN_YKW3_ACCOUNT_GRPC_API_KEY`       | API key for your account server gRPC service                                                                        | No (Assumed to be an open gRPC API)           |
| `PN_YKW3_FRIENDS_GRPC_HOST`          | Host name for your friends server gRPC service                                                                      | Yes                                           |
| `PN_YKW3_FRIENDS_GRPC_PORT`          | Port for your friends server gRPC service                                                                           | Yes                                           |
| `PN_YKW3_FRIENDS_GRPC_API_KEY`       | API key for your friends server gRPC service                                                                        | No (Assumed to be an open gRPC API)           |
| `PN_YKW3_HEALTH_CHECK_PORT`          | Port for the UDP health check                                                                                       | No                                            |
