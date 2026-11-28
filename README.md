`oci-registry` is an implementation of the OCI Registry spec with a filesystem storage back-end.

[简体中文](README-zh.md)

[[_TOC_]]

# Features
* Pull-through cache for _any_ registry, not just docker.io
	* This includes private, authenticated registries.  **This means that you can create an unauthenticated mirror of a private registry and expose it to the Internet.  Easily.  Don't do that.**
* Local filesystem storage back-end
* Small footprint; in my test system, the official `registry` uses approximately 130 MiB of memory to mirror docker.io; five replicas of `oci-registry` combined use approximately 60 MiB to mirror everything in [example.yaml](example.yaml), plus one private registry.  CPU is negligible for both.

# Limitations
* Pushing is not currently implemented; `oci-registry` only supports being a pull-through cache (a mirror) at this time.  Push support is planned.
* Authentication is not currently implemented, but is planned
* Only SHA256 content hashes are supported, but supporting other schemes is planned
* Connecting to `oci-registry` with TLS (https) is not supported and support will not be added.
	* [Using nginx as a TLS termination proxy][nginx-proxy] is easy, well-supported, and well-documented; if you require TLS between the client and `oci-registry`, that is the recommended configuration
	* Connecting to upstream registries with TLS is supported, recommended, and usually required.
* If two clients request the same blob simultaneously, it will be downloaded from upstream twice in parallel instead of having the later request wait for the download to finish, then serve it from cache.  There are no data corruption issues, but it is suboptimal.  No fix is currently planned, but I'm open to one.
* Has not yet had the [OCI distribution spec conformance test suite][oci-test-suite] run against it; only manual compatibility testing with `docker` and `containerd` has been performed.  This is planned after push support is implemented.

# Installation
## systemd (one-line install)
One-line install for Linux amd64 systems using systemd:
```bash
curl -fsSL https://raw.githubusercontent.com/cloudexts/oci-registry/main/install.sh | sudo bash
```

Override the default listen address:
```bash
curl -fsSL https://raw.githubusercontent.com/cloudexts/oci-registry/main/install.sh | sudo bash -s -- --listen 0.0.0.0:8080
```

The installer verifies the release SHA256, installs the binary to `/usr/local/bin/oci-registry`, writes configuration to `/etc/oci-registry/oci-registry.env`, stores the cache at `/var/lib/oci-registry`, and installs a hardened systemd unit.  Follow the logs with `journalctl -u oci-registry`.  See [install.sh](install.sh) for all available options.

NOTE:  `oci-registry` has no TLS or authentication of its own; it should sit behind a TLS-terminating reverse proxy such as [nginx][nginx-proxy].

## Prebuilt binary
Download the single release asset, make it executable, and run it:
```bash
curl -fL -o oci-registry https://github.com/cloudexts/oci-registry/releases/latest/download/oci-registry
chmod +x oci-registry
./oci-registry --listen 0.0.0.0:8080 filesystem --root /tmp/oci-mirror
```

## Build from source
```bash
cargo build --release --locked
./target/release/oci-registry --listen 0.0.0.0:8080 filesystem --root /tmp/oci-mirror
```

## Docker
Build a single-architecture image into the local Docker daemon:
```bash
docker buildx build --platform linux/amd64 -t oci-registry --load .
```
Build and push a multi-architecture (x86-64 and arm64) image with a single manifest:
```bash
docker buildx build --platform linux/amd64,linux/arm64 -t registry.example.com/oci-registry --push .
```
Run the image, mounting a volume for the cache:
```bash
docker run -p 8080:80 -v oci-mirror:/var/lib/oci-registry oci-registry filesystem --root /var/lib/oci-registry
```
The container listens on port 80.  Pass any of the configuration options described below as additional arguments.

# Upstream configuration
`oci-registry`'s default configuration is to mirror any registry for which it receives requests, connecting to upstream with HTTPS, rejecting invalid certs, and using the namespace as the upstream registry host - e.g. requests for `gcr.io` images will be made to https://gcr.io/ - with the exception of `docker.io`, which will be pointed to https://registry-1.docker.io

In short, `oci-registry`'s default configuration will work for most public registries, but can be added to with `--upstream-config-file`.  See [example.yaml](example.yaml) for real world examples, or the following contrived private registry example:
```yaml
# namespace and host are the only two required keys
- namespace: example.com
  host: registry.example.com
  # Connecting with TLS is the default
  tls: true
  # Requiring valid TLS certs is the default
  accept_invalid_certs: false
  # This hypothetical registry checks the HTTP User-Agent header to make sure there's no malarkey going on, so pretend to be containerd
  user_agent: "containerd/1.6.8"
  # This hypothetical registry requires authentication, so let's give it our username and password
  username: example
  password: hunter2
  # This hypothetical registry is used for active development, so let's _always_ see if we have the latest manifest for a given image
  manifest_invalidation_time: 0s
  # Blobs are identified by the SHA256 hash of their contents, so they probably won't change frequently, if ever
  blob_invalidation_time: 30d
```

To avoid having to store credentials in a plaintext file, they can be set by storing a JSON map in the `$UPSTREAM_CREDENTIALS` environment variable, like so:
```
UPSTREAM_CREDENTIALS='{"example.com": {"username": "example", "password": "hunter2"}, "docker.io": {"username": "aaa", "password": "bbb"}}'
```

# Examples
Client-specific configuration guides:
* [Docker](docs/docker.md)
* [containerd](docs/containerd.md) - covers config versions 2, 3 and 4
* [cri-o](docs/cri-o.md)

# Community
The Github repo is a mirror.  Project management is done in the [main repo][gitlab].  In addition, there is a [Matrix room][matrix].

[nginx-proxy]: https://docs.nginx.com/nginx/admin-guide/security-controls/terminating-ssl-http/
[oci-test-suite]: https://github.com/opencontainers/distribution-spec/tree/main/conformance
[gitlab]: https://gitlab.cronce.io/foss/oci-registry
[matrix]: https://matrix.to/#/%23oci-registry%3Acronce.io

