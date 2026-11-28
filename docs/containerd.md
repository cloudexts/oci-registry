# containerd

`containerd` sends the upstream registry namespace as a querystring parameter
with every request, so a single `oci-registry` instance can mirror any number of
registries.  For running `oci-registry` itself, see
[Installation](../README.md#installation) and
[Upstream configuration](../README.md#upstream-configuration).

## Configuration versions

The registry stanza moved as the CRI plugin was reorganised.  Pick the stanza
that matches your `config.toml` version:

| Config version | Minimum containerd | CRI plugin |
| --- | --- | --- |
| 2 | 1.3+ | `io.containerd.grpc.v1.cri` |
| 3 | 2.0+ | `io.containerd.cri.v1.images` and `io.containerd.cri.v1.runtime` |
| 4 | 2.3+ | `io.containerd.cri.v1.images` and `io.containerd.cri.v1.runtime` |

Version 3 split the CRI plugin in two.  Version 4 is the latest and moved the
top-level server sections into plugins such as
`[plugins."io.containerd.server.v1.grpc"]`, `.ttrpc`, `.debug` and `.metrics`.
Those server sections are unrelated to registry configuration.  The registry
stanza is identical in versions 3 and 4.

The recommended approach for every version is `config_path` plus a `hosts.toml`
per registry.  The older `registry.mirrors` and `registry.configs` keys are
deprecated; use `config_path` instead.

## config.toml

Add the stanza for your version to `/etc/containerd/config.toml`.

Version 2 (containerd 1.3+):

```toml
version = 2

[plugins."io.containerd.grpc.v1.cri".registry]
  config_path = "/etc/containerd/certs.d"
```

Version 3 (containerd 2.0+):

```toml
version = 3

[plugins."io.containerd.cri.v1.images".registry]
  config_path = "/etc/containerd/certs.d"
```

Version 4 (containerd 2.3+):

```toml
version = 4

[plugins."io.containerd.cri.v1.images".registry]
  config_path = "/etc/containerd/certs.d"
```

`version = 4` requires containerd 2.3 or newer.  If your file is on an older
version, `containerd config migrate` upgrades it in place.  As noted above, the
registry stanza is the same for versions 3 and 4.

## hosts.toml

With `config_path` set, create one directory per registry under
`/etc/containerd/certs.d` and a `hosts.toml` inside it.  For Docker Hub, create
`/etc/containerd/certs.d/docker.io/hosts.toml`:

```toml
server = "https://registry-1.docker.io"

[host."http://oci-registry:8080"]
  capabilities = ["pull", "resolve"]
```

For `gcr.io`, create `/etc/containerd/certs.d/gcr.io/hosts.toml`:

```toml
server = "https://gcr.io"

[host."http://oci-registry:8080"]
  capabilities = ["pull", "resolve"]
```

Replace `oci-registry:8080` with the address where your instance listens.  The
`server` entry keeps the original registry as the fallback, and `capabilities`
limits the mirror to pulls and resolves, so pushes still go to the original
host.  If the mirror fails, containerd falls back to the original host.

containerd 2.1+ uses the Transfer Service for pulls by default.  `config_path`
remains supported there; the old mirrors, configs and auths TOML keys are not.

## Restart and verify

```bash
systemctl restart containerd
```

Then pull an image through the mirror to confirm the configuration, for example:

```bash
ctr images pull docker.io/library/busybox:latest
```

See the [containerd registry configuration docs][containerd-hosts] and the
[deprecated registry docs][containerd-deprecated] for more background.

[containerd-hosts]: https://github.com/containerd/containerd/blob/main/docs/cri/config.md#registry-configuration
[containerd-deprecated]: https://github.com/containerd/containerd/blob/main/docs/cri/registry.md#configure-registry-endpoint
