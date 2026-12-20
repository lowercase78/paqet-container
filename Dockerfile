# syntax=docker/dockerfile:1

# paqet requires cgo and libpcap, so build a fully static Linux binary in a
# throwaway Alpine stage and ship only the binary plus license/docs at runtime.

FROM golang:1.27.5-alpine3.25 AS builder

# Upstream source and pinned dependency versions. Override with --build-arg.
ARG UPSTREAM_REPO=https://github.com/hanselime/paqet.git
ARG UPSTREAM_REF=5940492990323478efab1023df8ad9013d83ba37
ARG LIBPCAP_VERSION=1.10.6
ARG LIBPCAP_SHA256=872dd11337fe1ab02ad9d4fee047c9da244d695c6ddf34e2ebb733efd4ed8aa9
# Optional override for the version reported by `paqet version`. When empty it
# is derived from the upstream git checkout (e.g. v1.0.0-alpha.21-14-g5940492).
ARG PAQET_VERSION=

RUN apk add --no-cache \
      bison \
      build-base \
      ca-certificates \
      file \
      flex \
      git \
      linux-headers \
      wget

# Build a static libpcap, mirroring the upstream release workflow.
WORKDIR /tmp/libpcap
RUN wget -q -O libpcap.tar.gz \
      "https://www.tcpdump.org/release/libpcap-${LIBPCAP_VERSION}.tar.gz" \
    && echo "${LIBPCAP_SHA256}  libpcap.tar.gz" | sha256sum -c - \
    && tar -xzf libpcap.tar.gz --strip-components=1 \
    && ./configure \
      --prefix=/opt/libpcap \
      --disable-shared \
      --disable-dbus \
      --disable-bluetooth \
      --disable-usb \
      --with-pcap=linux \
    && make -j"$(nproc)" \
    && make install \
    && rm -rf /tmp/libpcap

# Fetch paqet at a pinned upstream commit.
WORKDIR /
RUN git clone --quiet "${UPSTREAM_REPO}" /src \
    && git -C /src checkout --quiet --detach "${UPSTREAM_REF}"

WORKDIR /src
ENV CGO_ENABLED=1
RUN set -eu; \
    COMMIT="$(git rev-parse HEAD)"; \
    TAG="$(git describe --tags --exact-match 2>/dev/null || echo unknown)"; \
    DESCRIBE="$(git describe --tags --always --dirty 2>/dev/null || printf '%s' "$COMMIT")"; \
    VERSION="${PAQET_VERSION:-$DESCRIBE}"; \
    BUILD_TIME="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"; \
    echo "Building paqet ${VERSION} (${COMMIT})"; \
    CGO_CFLAGS="-I/opt/libpcap/include" \
    CGO_LDFLAGS="-L/opt/libpcap/lib -lpcap" \
    go build -trimpath \
      -ldflags "-s -w -buildid= -linkmode external -extldflags '-static' \
        -X 'paqet/cmd/version.Version=${VERSION}' \
        -X 'paqet/cmd/version.GitCommit=${COMMIT}' \
        -X 'paqet/cmd/version.GitTag=${TAG}' \
        -X 'paqet/cmd/version.BuildTime=${BUILD_TIME}'" \
      -o /out/paqet ./cmd/main.go; \
    file /out/paqet; \
    file /out/paqet | grep -q 'statically linked'; \
    chmod 0755 /out/paqet


FROM alpine:3.25.1 AS runtime

ARG UPSTREAM_REF=5940492990323478efab1023df8ad9013d83ba37
ARG IMAGE_VERSION=dev

LABEL org.opencontainers.image.title="paqet-container" \
      org.opencontainers.image.description="Docker image for paqet, a KCP-based raw-packet proxy." \
      org.opencontainers.image.source="https://github.com/lowercase78/paqet-container" \
      org.opencontainers.image.url="https://github.com/lowercase78/paqet-container" \
      org.opencontainers.image.upstream="https://github.com/hanselime/paqet" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.revision="${UPSTREAM_REF}" \
      org.opencontainers.image.licenses="MIT"

# ca-certificates keeps DNS/TLS working if upstream starts making outbound
# HTTPS connections; the binary itself is statically linked.
RUN apk add --no-cache ca-certificates \
    && mkdir -p /etc/paqet /usr/share/licenses/paqet /usr/share/doc/paqet/examples

COPY --from=builder /out/paqet /usr/local/bin/paqet
COPY --chmod=0644 LICENSE /usr/share/licenses/paqet/LICENSE
COPY --from=builder --chmod=0644 /src/README.md /usr/share/doc/paqet/README.upstream.md
COPY --from=builder --chmod=0644 /src/example/ /usr/share/doc/paqet/examples/

# paqet opens raw sockets and pcap handles, so the container runs as root.
# Drop all capabilities and add back only NET_RAW (see README.md).
WORKDIR /etc/paqet
EXPOSE 9999/tcp 1080/tcp
STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/paqet"]
CMD ["run", "-c", "/etc/paqet/config.yaml"]
