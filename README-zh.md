`oci-registry` 是 OCI Registry 规范的一个实现，采用文件系统存储后端。

[English](README.md)

[[_TOC_]]

# 功能特性
* 为 _任意_ registry 提供拉取穿透缓存，而不仅限于 docker.io
	* 这包括私有、需要认证的 registry。**这意味着你可以创建一个私有 registry 的未认证镜像，并将其暴露到互联网上。轻而易举。不要这样做。**
* 本地文件系统存储后端
* 占用空间小；在我的测试系统中，官方 `registry` 镜像 docker.io 大约使用 130 MiB 内存；五个 `oci-registry` 副本合计大约使用 60 MiB 来镜像 [example.yaml](example.yaml) 中的所有内容，外加一个私有 registry。两者的 CPU 占用都可以忽略不计。

# 限制
* 目前尚未实现推送；`oci-registry` 目前仅支持作为拉取穿透缓存（镜像）使用。推送支持已列入计划。
* 目前尚未实现认证，但已列入计划
* 仅支持 SHA256 内容哈希，但支持其他方案已列入计划
* 不支持使用 TLS（https）连接 `oci-registry`，并且不会添加此支持。
	* [使用 nginx 作为 TLS 终止代理][nginx-proxy] 简单、支持良好且有完善文档；如果你需要在客户端与 `oci-registry` 之间使用 TLS，这是推荐的配置
	* 使用 TLS 连接上游 registry 是受支持的、推荐的，且通常是必需的。
* 如果两个客户端同时请求同一个 blob，它将从上游并行下载两次，而不是让后到的请求等待下载完成后再从缓存提供。这不存在数据损坏问题，但并不理想。目前没有修复计划，不过我乐意接受相关方案。
* 尚未对其运行 [OCI distribution spec 一致性测试套件][oci-test-suite]；只进行了与 `docker` 和 `containerd` 的手动兼容性测试。这项工作计划在实现推送支持之后进行。

# 安装
## systemd（一行命令安装）
适用于使用 systemd 的 Linux amd64 系统的一行命令安装：
```bash
curl -fsSL https://raw.githubusercontent.com/cloudexts/oci-registry/main/install.sh | sudo bash
```

覆盖默认监听地址：
```bash
curl -fsSL https://raw.githubusercontent.com/cloudexts/oci-registry/main/install.sh | sudo bash -s -- --listen 0.0.0.0:8080
```

安装程序会校验 release 的 SHA256，将二进制安装到 `/usr/local/bin/oci-registry`，把配置写入 `/etc/oci-registry/oci-registry.env`，将缓存存储在 `/var/lib/oci-registry`，并安装一个加固过的 systemd unit。使用 `journalctl -u oci-registry` 跟踪日志。所有可用选项请参见 [install.sh](install.sh)。

注意： `oci-registry` 自身不带 TLS 或认证；它应当位于一个 TLS 终止反向代理之后，例如 [nginx][nginx-proxy]。

## 预编译二进制
下载单个 release 资源，使其可执行，然后运行：
```bash
curl -fL -o oci-registry https://github.com/cloudexts/oci-registry/releases/latest/download/oci-registry
chmod +x oci-registry
./oci-registry --listen 0.0.0.0:8080 filesystem --root /tmp/oci-mirror
```

## 从源码构建
```bash
cargo build --release --locked
./target/release/oci-registry --listen 0.0.0.0:8080 filesystem --root /tmp/oci-mirror
```

## Docker
构建一个单架构镜像到本地 Docker daemon：
```bash
docker buildx build --platform linux/amd64 -t oci-registry --load .
```
构建并推送一个带单一 manifest 的多架构（x86-64 与 arm64）镜像：
```bash
docker buildx build --platform linux/amd64,linux/arm64 -t registry.example.com/oci-registry --push .
```
运行该镜像，并为缓存挂载一个卷：
```bash
docker run -p 8080:80 -v oci-mirror:/var/lib/oci-registry oci-registry filesystem --root /var/lib/oci-registry
```
容器监听 80 端口。将下文描述的任何配置选项作为附加参数传入。

# 上游配置
`oci-registry` 的默认配置是镜像它收到请求的任何 registry，使用 HTTPS 连接上游，拒绝无效证书，并使用命名空间作为上游 registry 主机，例如对 `gcr.io` 镜像的请求将被发往 https://gcr.io/，但 `docker.io` 例外，它将被指向 https://registry-1.docker.io

简而言之，`oci-registry` 的默认配置适用于大多数公共 registry，但可以通过 `--upstream-config-file` 进行追加。真实世界示例请参见 [example.yaml](example.yaml)，或下面这个虚构的私有 registry 示例：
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

为了避免将凭据存储在明文文件中，可以通过在 `$UPSTREAM_CREDENTIALS` 环境变量中存储一个 JSON 映射来设置它们，如下所示：
```
UPSTREAM_CREDENTIALS='{"example.com": {"username": "example", "password": "hunter2"}, "docker.io": {"username": "aaa", "password": "bbb"}}'
```

# 示例
针对特定客户端的配置指南：
* [Docker](docs/docker.md)
* [containerd](docs/containerd.md)：涵盖配置版本 2、3 和 4
* [cri-o](docs/cri-o.md)

# 社区
Github 仓库是一个镜像。项目管理在[主仓库][gitlab]中进行。此外，还有一个 [Matrix 房间][matrix]。

[nginx-proxy]: https://docs.nginx.com/nginx/admin-guide/security-controls/terminating-ssl-http/
[oci-test-suite]: https://github.com/opencontainers/distribution-spec/tree/main/conformance
[gitlab]: https://gitlab.cronce.io/foss/oci-registry
[matrix]: https://matrix.to/#/%23oci-registry%3Acronce.io

