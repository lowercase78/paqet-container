# paqet-container

[![Docker workflow](https://github.com/lowercase78/paqet-container/actions/workflows/docker.yml/badge.svg)](https://github.com/lowercase78/paqet-container/actions/workflows/docker.yml)

A minimal Docker image for [paqet](https://github.com/hanselime/paqet), the
KCP-based raw-packet proxy. The image builds `paqet` from a pinned upstream
commit, links [libpcap](https://www.tcpdump.org/) statically, and ships the
result on Alpine Linux.

> This is a community packaging project and is not affiliated with or endorsed
> by the paqet author. For how paqet works, configuration options, and
> troubleshooting, read the [upstream README](https://github.com/hanselime/paqet#readme).

## Image

| | |
| --- | --- |
| Registry | `ghcr.io/lowercase78/paqet-container` |
| Platforms | `linux/amd64`, `linux/arm64`, `linux/arm/v7` |
| Upstream source | `hanselime/paqet` @ `5940492990323478efab1023df8ad9013d83ba37` (`v1.0.0-alpha.21-14-g5940492`) |
| License | MIT (upstream license bundled in the image) |

Published tags are created by the Docker workflow:

- `latest` and `master` on pushes to `master`
- `1.2.3` and `1.2` for tags such as `v1.2.3`
- `sha-<full-git-sha>` for every published commit
- Pull requests build the image without publishing it

## Requirements

- A **Linux** Docker host (Docker Engine or a Linux VM). paqet captures and
  injects packets on a real network interface, so the container must run with
  host networking and access to that interface.
- The `NET_RAW` Linux capability (the container runs as root with all other
  capabilities dropped).
- A paqet `config.yaml` that uses the **host's** interface name, IP address, and
  gateway MAC address. Containers use host networking, so `eth0`, `ens3`,
  `enp...`, etc. are the host's interfaces.
- On a paqet **server**, the upstream `iptables` rules must be applied on the
  host (see [Server firewall rules](#server-firewall-rules)).

> Docker Desktop on Windows/macOS does not expose the physical network adapter
> to Linux containers the way a Linux host does. Run this image on a Linux
> server/VM, or use the upstream native `paqet` binary on other platforms.

## Quick start

Pull the image and generate a secret key:

```bash
docker pull ghcr.io/lowercase78/paqet-container:latest
docker run --rm ghcr.io/lowercase78/paqet-container:latest secret
```

Download the upstream example configs:

```bash
curl -fsSLO https://raw.githubusercontent.com/hanselime/paqet/master/example/client.yaml.example
curl -fsSLO https://raw.githubusercontent.com/hanselime/paqet/master/example/server.yaml.example
cp server.yaml.example server.yaml   # or client.yaml.example -> client.yaml
```

Edit the YAML file for your host:

- `role`: `"server"` or `"client"`
- `network.interface`: the host NIC, for example `"eth0"`
- `network.ipv4.addr`: the host's local IPv4 and port; clients normally use
  port `0`, servers must match `listen.addr`
- `network.ipv4.router_mac`: the gateway MAC address
- `server.addr` (client) or `listen.addr` (server): the peer/port
- `transport.kcp.key`: a key from `paqet secret`, identical on both sides

The same examples are also baked into the image:

```bash
docker run --rm --entrypoint cat ghcr.io/lowercase78/paqet-container:latest \
  /usr/share/doc/paqet/examples/server.yaml.example
```

### Run the client

```bash
docker run -d \
  --name paqet-client \
  --restart unless-stopped \
  --network host \
  --cap-drop ALL \
  --cap-add NET_RAW \
  --security-opt no-new-privileges:true \
  -v "$PWD/client.yaml:/etc/paqet/config.yaml:ro" \
  ghcr.io/lowercase78/paqet-container:latest
```

The SOCKS5 listener in the example binds `127.0.0.1:1080` on the host. Test it
from the host:

```bash
curl -v https://httpbin.org/ip --proxy socks5h://127.0.0.1:1080
```

### Run the server

```bash
docker run -d \
  --name paqet-server \
  --restart unless-stopped \
  --network host \
  --cap-drop ALL \
  --cap-add NET_RAW \
  --security-opt no-new-privileges:true \
  -v "$PWD/server.yaml:/etc/paqet/config.yaml:ro" \
  ghcr.io/lowercase78/paqet-container:latest
```

Check logs and stop gracefully:

```bash
docker logs -f paqet-server
docker stop paqet-server
```

### Server firewall rules

Apply these rules on the **host** (not inside the container) using your server
port in place of `<PORT>`. They stop the kernel from sending TCP RST packets
and tracking connections that paqet handles itself.

```bash
sudo iptables -t raw -A PREROUTING -p tcp --dport <PORT> -j NOTRACK
sudo iptables -t raw -A OUTPUT -p tcp --sport <PORT> -j NOTRACK
sudo iptables -t mangle -A OUTPUT -p tcp --sport <PORT> --tcp-flags RST RST -j DROP
```

Use a non-standard port (the example uses `9999`) and see the
[upstream README](https://github.com/hanselime/paqet#critical-firewall-configuration)
for persistence and alternative rules.

### Docker Compose

`compose.yaml` runs a single paqet container with the same hardened settings.
Place the configuration at `./config.yaml` and start it:

```bash
cp server.yaml config.yaml   # or client.yaml
docker compose up -d --build
docker compose logs -f
```

To use the published image instead of building locally:

```bash
docker compose pull
docker compose up -d --no-build
```

### Other commands

The entrypoint is `paqet`; the default command is
`run -c /etc/paqet/config.yaml`. Pass another subcommand to override it:

```bash
IMAGE=ghcr.io/lowercase78/paqet-container:latest

docker run --rm "$IMAGE" version
docker run --rm "$IMAGE" secret
docker run --rm "$IMAGE" --help

# ping/dump need a mounted client/server config respectively
docker run --rm --network host --cap-drop ALL --cap-add NET_RAW \
  -v "$PWD/client.yaml:/etc/paqet/config.yaml:ro" \
  "$IMAGE" ping -c /etc/paqet/config.yaml
```

## Image contents

| Path | Description |
| --- | --- |
| `/usr/local/bin/paqet` | Statically linked paqet binary |
| `/etc/paqet/config.yaml` | Expected config path (mount your config read-only here) |
| `/usr/share/licenses/paqet/LICENSE` | Upstream MIT license |
| `/usr/share/doc/paqet/README.upstream.md` | Upstream README |
| `/usr/share/doc/paqet/examples/` | Upstream client/server example configs |

`EXPOSE 9999/tcp 1080/tcp` is informational; with `--network host`, ports come
directly from your configuration.

## Build locally

```bash
git clone https://github.com/lowercase78/paqet-container.git
cd paqet-container
docker build -t paqet-container:local .
docker run --rm paqet-container:local version
```

Multi-platform build with Buildx (requires QEMU for foreign architectures):

```bash
docker buildx build \
  --platform linux/amd64,linux/arm64,linux/arm/v7 \
  -t paqet-container:local .
```

Build-time arguments:

| Argument | Default | Purpose |
| --- | --- | --- |
| `UPSTREAM_REPO` | `https://github.com/hanselime/paqet.git` | paqet git repository |
| `UPSTREAM_REF` | pinned commit | Branch, tag, or commit to build |
| `LIBPCAP_VERSION` | `1.10.6` | libpcap version compiled statically |
| `LIBPCAP_SHA256` | pinned hash | SHA-256 verification for the libpcap tarball |
| `PAQET_VERSION` | derived from `git describe` | Overrides the version printed by `paqet version` |
| `IMAGE_VERSION` | `dev` | Value for the `org.opencontainers.image.version` label |

The build fetches the upstream source, libpcap, and Go modules from the
internet; nothing from upstream is vendored. The build fails if libpcap's
checksum does not match or if the resulting binary is not statically linked.

## Updating paqet

1. Find the desired upstream commit or tag.
2. Update `UPSTREAM_REF` in `Dockerfile` and rebuild; commit and push the change
   to publish a new image from the workflow.
3. Dependabot checks the Docker base images and GitHub Actions weekly.

## Security notes

Running a container with host networking and `NET_RAW` gives it powerful packet
access to the host network. Only run configs and images you trust, prefer the
`--cap-drop ALL --cap-add NET_RAW` example above, do not expose the SOCKS5
listener publicly unless intentional, and consider pinning the image by digest
in production.

## License

[MIT](LICENSE). Upstream paqet is Copyright (c) 2025 hanselime and licensed
under the MIT License; the upstream license text is reproduced verbatim in
[`LICENSE`](LICENSE) and copied into the image at
`/usr/share/licenses/paqet/LICENSE`. This repository's Docker packaging is
provided under the same MIT terms.
