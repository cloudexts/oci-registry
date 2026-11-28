# cri-o

`cri-o` uses the common [`registries.conf`][registries-conf] configuration file
to specify which registries to mirror.  Each registry needs a mirror entry
pointing at `oci-registry`, and the mirror location includes a path prefix that
names the upstream registry.  That prefix is how `oci-registry` knows which
registry a request belongs to.

For running `oci-registry` itself, see [Installation](../README.md#installation)
and [Upstream configuration](../README.md#upstream-configuration).

Add the following to `/etc/containers/registries.conf`:

```
[[registry]]
location = "docker.io"
[[registry.mirror]]
location = "oci-registry:8080/docker.io"
insecure = true

[[registry]]
location = "gcr.io"
[[registry.mirror]]
location = "oci-registry:8080/gcr.io"
insecure = true
```

`insecure = true` is required because `oci-registry` serves plain HTTP.  Replace
`oci-registry:8080` with the address where your instance listens.

Restart cri-o to apply the change:

```bash
systemctl restart crio
```

The original registries remain the fallback and the destination for pushes.
If the mirror is unavailable or a pull fails, cri-o uses the original registry.

[registries-conf]: https://github.com/containers/image/blob/main/docs/containers-registries.conf.5.md#remapping-and-mirroring-registries
