# Build on the same Debian release as eceasy/cli-proxy-api, so the shared
# libraries link against the glibc they are loaded into.
FROM golang:1.27-bookworm@sha256:d545147393d9f53226bb60624f0f53a6173493c9d3eb456ec800e15b9152036e AS build
WORKDIR /src
COPY . .
# Each directory with a main package is one plugin, named after it.
RUN for plugin in clickhouse-archive soonest-reset; do \
    CGO_ENABLED=1 go build -trimpath -buildvcs=false -buildmode=c-shared \
      -o "/out/$plugin.so" "./$plugin" || exit 1; \
  done \
  && CGO_ENABLED=0 go build -trimpath -buildvcs=false \
    -o /out/normalizer/normalize-conversations ./normalize-conversations \
  && cp normalize-conversations/normalize.sh normalize-conversations/*.sql /out/normalizer/

# CLIProxyAPI's init container copies the plugins into its plugin directory,
# and the LLM normalizer's copies /normalizer next to clickhouse-client.
FROM busybox:1.38.0@sha256:60b3536cdae28c42a469bc8291dbedbf721fee7507b4ddb0f6e1b8a79e88e339
COPY --from=build /out/*.so /plugin/
COPY --from=build /out/normalizer /normalizer/
