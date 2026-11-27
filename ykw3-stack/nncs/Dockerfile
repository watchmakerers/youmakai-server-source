FROM golang:1.25-alpine3.22 AS build
WORKDIR /src
COPY go.mod *.go ./
RUN CGO_ENABLED=0 go build -o /nncs .

FROM scratch
COPY --from=build /nncs /nncs
USER 65534:65534
ENTRYPOINT ["/nncs"]
