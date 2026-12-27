FROM docker.io/library/golang:1.27.5-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS build
WORKDIR /src
RUN apk add --no-cache build-base patch
ADD --checksum=sha256:8405e8e75142e8a1aaddc0812b791f0bc7b681eed77c9e56e9e890295e2e96db https://codeload.github.com/netbirdio/netbird/tar.gz/4e4ed365f7691babb7a44d5d5be85a70784ea8a9 /tmp/netbird.tar.gz
RUN tar -xzf /tmp/netbird.tar.gz --strip-components=1
COPY images.patch /tmp/images.patch
RUN patch -p1 < /tmp/images.patch
ENV CGO_ENABLED=0
# The proxy package's tests import the management store, whose SQLite driver
# only compiles with cgo. The binary itself is built without cgo, as upstream.
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    go test ./proxy/internal/llm ./proxy/internal/middleware/bodytap \
      ./proxy/internal/middleware/builtin/llm_request_parser \
      ./proxy/internal/middleware/builtin/llm_response_parser \
      ./proxy/internal/middleware/builtin/llm_router \
      ./proxy/internal/middleware/builtin/llm_guardrail && \
    CGO_ENABLED=1 go test ./proxy/internal/proxy -run 'TestImagesHTTPForwarding|TestResponsesWebsocketForwarding' -count=1 && \
    go build -trimpath -ldflags='-s -w -X main.Version=0.85.2-infra-images -X github.com/netbirdio/netbird/version.version=0.85.2-infra-images' \
      -o /out/netbird-proxy ./proxy/cmd/proxy

# Preserve upstream's CA certificates, UID, shell and filesystem layout.
FROM docker.io/netbirdio/reverse-proxy:0.85.2@sha256:18c335ee67f6bb986efaf0f5d7a11352e58ea01c2af76e5b44ef6936d7a9a8a1
COPY --from=build /out/netbird-proxy /go/bin/netbird-proxy
