FROM docker.io/library/golang:1.27.4-alpine@sha256:70bd7ddea8b6cbe5d6943cde279d6b67feb10cc924fb9100d1d8757c1575b280 AS build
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
FROM docker.io/netbirdio/reverse-proxy:0.84.1@sha256:7479216e4e2be04c8b8f03689d72bf913e1e24e5f2416cf89e52dc406fcbafc4
COPY --from=build /out/netbird-proxy /go/bin/netbird-proxy
