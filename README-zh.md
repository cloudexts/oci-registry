`oci-registry` 是 OCI Registry 规范的一个实现，采用文件系统存储后端。

[English](README.md)

[[_TOC_]]

# 功能特性

* 为任意 registry 提供拉取穿透缓存（pull-through cache），不限于 docker.io
	* 支持私有 registry 和带认证的 registry。该实例不校验客户端身份，任何能访问它的客户端都可以拉取这些上游内容。
* 本地文件系统存储后端
* 资源占用低。在测试环境中，官方 `registry` 镜像 docker.io 时约占用 130 MiB 内存；5 个 `oci-registry` 副本合计约占用 60 MiB 内存，可覆盖 [example.yaml](example.yaml) 中列出的全部 registry 及一个私有 registry。两者的 CPU 占用均可忽略。

# 限制

* 尚未实现推送，目前仅支持拉取穿透缓存。
* 尚未实现认证。
* 仅支持 SHA256 内容摘要。
* 不支持 TLS，也没有实现计划。若客户端与 `oci-registry` 之间需要 TLS，应在其前方部署 TLS 终止反向代理，例如 [nginx][nginx-proxy]。到上游 registry 的连接支持 TLS，建议启用。
* 两个客户端同时请求同一个 blob 时，会并行从上游下载两次，而不是等待首个请求完成并复用缓存。不会造成数据损坏，但会产生重复下载。
* 尚未通过 [OCI distribution spec 一致性测试套件][oci-test-suite]，目前仅完成与 `docker`、`containerd` 的手工兼容性测试。一致性测试计划在实现推送后开展。

# 安装

## systemd（一键安装）

适用于 Linux amd64 和 systemd。默认监听 `0.0.0.0:5000`：

```bash
curl -fsSL https://raw.githubusercontent.com/cloudexts/oci-registry/main/install.sh | sudo bash
```

通过 `--listen` 指定其他监听地址：

```bash
curl -fsSL https://raw.githubusercontent.com/cloudexts/oci-registry/main/install.sh | sudo bash -s -- --listen 0.0.0.0:8080
```

安装程序执行以下操作：

* 从 GitHub Release 下载 `oci-registry`，并校验 SHA256
* 将二进制安装到 `/usr/local/bin/oci-registry`
* 创建系统用户 `oci-registry`
* 将配置写入 `/etc/oci-registry/oci-registry.env`
* 安装、启用并启动 `oci-registry.service`

缓存位于 `/var/lib/oci-registry`，日志通过 `journalctl -u oci-registry` 查看。完整参数见 [install.sh](install.sh)。

`oci-registry` 本身不提供 TLS 和认证，应部署在 TLS 终止反向代理之后。

## 预编译二进制

从 Release 下载二进制，赋予执行权限后运行：

```bash
curl -fL -o oci-registry https://github.com/cloudexts/oci-registry/releases/latest/download/oci-registry
chmod +x oci-registry
./oci-registry --listen 0.0.0.0:8080 filesystem --root /tmp/oci-mirror
```

## 源码构建

```bash
cargo build --release --locked
./target/release/oci-registry --listen 0.0.0.0:8080 filesystem --root /tmp/oci-mirror
```

## Docker

构建单架构镜像并加载到本地 Docker：

```bash
docker buildx build --platform linux/amd64 -t oci-registry --load .
```

构建并推送 amd64/arm64 多架构镜像：

```bash
docker buildx build --platform linux/amd64,linux/arm64 -t registry.example.com/oci-registry --push .
```

运行容器，并为缓存挂载数据卷：

```bash
docker run -p 8080:80 -v oci-mirror:/var/lib/oci-registry oci-registry filesystem --root /var/lib/oci-registry
```

容器监听 80 端口。其他配置项作为附加参数传入。

# 上游配置

未单独配置的 registry 按以下默认规则处理：以 namespace 作为上游主机名，通过 HTTPS 连接并校验证书，例如请求 `gcr.io` 的镜像时访问 https://gcr.io/。`docker.io` 例外，固定映射到 https://registry-1.docker.io。

默认规则适用于多数公共 registry。需要自定义 host、TLS、认证或缓存有效期时，通过 `--upstream-config-file` 指定 YAML 配置文件，格式参见 [example.yaml](example.yaml)：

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

凭据也可以不写入配置文件，改为通过 `$UPSTREAM_CREDENTIALS` 以 JSON 映射提供：

```
UPSTREAM_CREDENTIALS='{"example.com": {"username": "example", "password": "hunter2"}, "docker.io": {"username": "aaa", "password": "bbb"}}'
```

# 客户端配置

* [Docker](docs/docker.md)
* [containerd](docs/containerd.md)：`config.toml` 版本 2、3、4
* [cri-o](docs/cri-o.md)

# 社区

GitHub 仓库为镜像，项目管理在 [GitLab 主仓库][gitlab] 进行。另有一个 [Matrix 房间][matrix]。

[nginx-proxy]: https://docs.nginx.com/nginx/admin-guide/security-controls/terminating-ssl-http/
[oci-test-suite]: https://github.com/opencontainers/distribution-spec/tree/main/conformance
[gitlab]: https://gitlab.cronce.io/foss/oci-registry
[matrix]: https://matrix.to/#/%23oci-registry%3Acronce.io
