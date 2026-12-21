FROM docker.io/library/golang:1.27.5-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS build
WORKDIR /src
RUN apk add --no-cache patch
ADD --checksum=sha256:d28a439cf8dcd56214ad248eb2fe576bd4303567a32166c6696e33c1fdbee108 https://codeload.github.com/netbirdio/netbird/tar.gz/f47ace7d52a182d2ee75e6d821c26260e601c89e /tmp/netbird.tar.gz
RUN tar -xzf /tmp/netbird.tar.gz --strip-components=1
COPY images.patch /tmp/images.patch
RUN patch -p1 < /tmp/images.patch
ENV CGO_ENABLED=0
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    go test ./proxy/internal/llm ./proxy/internal/middleware/bodytap \
      ./proxy/internal/middleware/builtin/llm_request_parser \
      ./proxy/internal/middleware/builtin/llm_response_parser \
      ./proxy/internal/middleware/builtin/llm_router \
      ./proxy/internal/middleware/builtin/llm_guardrail && \
    go test ./proxy/internal/proxy -run 'TestImagesHTTPForwarding|TestResponsesWebsocketForwarding' -count=1 && \
    go build -trimpath -ldflags='-s -w -X main.Version=0.81.3-infra-images -X github.com/netbirdio/netbird/version.version=0.81.3-infra-images' \
      -o /out/netbird-proxy ./proxy/cmd/proxy

# Preserve upstream's CA certificates, UID, shell and filesystem layout.
FROM docker.io/netbirdio/reverse-proxy:0.85.2@sha256:18c335ee67f6bb986efaf0f5d7a11352e58ea01c2af76e5b44ef6936d7a9a8a1
COPY --from=build /out/netbird-proxy /go/bin/netbird-proxy
