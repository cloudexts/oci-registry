# Docker

Docker can mirror one registry, Docker Hub (`docker.io`), through the
`registry-mirrors` option in `daemon.json`.  Point it at `oci-registry`:

```json
{
	"registry-mirrors": ["http://oci-registry:8080"]
}
```

The file lives at `/etc/docker/daemon.json` on most Linux distributions.  If
`oci-registry` runs on another host or port, replace `oci-registry:8080` with
the real address.

Restart Docker to apply the change:

```bash
systemctl restart docker
# or, on systems without systemd
service docker restart
```

After the restart, pulls from Docker Hub go through `oci-registry`.  The mirror
option applies to Docker Hub pulls only; Docker cannot mirror other registries
this way.

`oci-registry` serves plain HTTP.  That is fine on a local network.  If traffic
to the mirror crosses an untrusted network, put a TLS-terminating proxy such as
[nginx][nginx-proxy] in front and use the proxy address here.

For running `oci-registry` itself, see [Installation](../README.md#installation)
and [Upstream configuration](../README.md#upstream-configuration).

[nginx-proxy]: https://docs.nginx.com/nginx/admin-guide/security-controls/terminating-ssl-http/
