#!/usr/bin/env bash
#
# install.sh - one-click installer for oci-registry as a systemd service.
#
# oci-registry is an OCI Registry implementation that acts as a pull-through
# cache (mirror) for any upstream registry.  This script installs a prebuilt
# amd64 binary from a GitHub release, creates a dedicated system user, writes a
# recommended configuration, and runs it as a hardened systemd unit.
#
# One-liner (run as root):
#   curl -fsSL https://raw.githubusercontent.com/cloudexts/oci-registry/main/install.sh | sudo bash
#
# With overrides (flags are needed behind sudo):
#   curl -fsSL .../install.sh | sudo bash -s -- --listen 0.0.0.0:5000
#
# Environment overrides (export before sudo -E, or prefix the command):
#   OCI_REGISTRY_VERSION         release tag to install          (default: latest)
#   OCI_REGISTRY_LISTEN          listen address                  (default: 0.0.0.0:5000)
#   OCI_REGISTRY_DEFAULT_NAMESPACE  namespace for clients without ns (default: docker.io)
#   OCI_REGISTRY_CHECK_CACHE_DIGEST validate cached blob digests (default: false)
#   OCI_REGISTRY_RUST_LOG        tracing filter for logs         (default: info)
#   OCI_REGISTRY_SHA256          expected sha256 ("sha256:<hex>" or "<hex>") of the binary
#   OCI_REGISTRY_BINARY          install a local binary instead of downloading
#
# Flags:
#   --version <tag>      same as OCI_REGISTRY_VERSION
#   --listen <addr>      same as OCI_REGISTRY_LISTEN
#   --force-config       overwrite an existing /etc/oci-registry/oci-registry.env
#   -h, --help           show this help
#
# Supported platforms: x86-64 (amd64) Linux with systemd.
set -euo pipefail

readonly REPO="cloudexts/oci-registry"
readonly ASSET="oci-registry"

readonly SERVICE_NAME="oci-registry"
readonly SERVICE_USER="oci-registry"
readonly SERVICE_GROUP="oci-registry"
readonly BIN="/usr/local/bin/oci-registry"
readonly CONFIG_DIR="/etc/oci-registry"
readonly ENV_FILE="${CONFIG_DIR}/oci-registry.env"
readonly UNIT_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
readonly DATA_DIR="/var/lib/oci-registry"

# Fallback tag used only when the latest release cannot be resolved.  Must stay
# in sync with Cargo.toml; release.yml enforces this on every release.
readonly PINNED_VERSION="v0.5.0"

VERSION="${OCI_REGISTRY_VERSION:-latest}"
LISTEN="${OCI_REGISTRY_LISTEN:-0.0.0.0:5000}"
DEFAULT_NAMESPACE="${OCI_REGISTRY_DEFAULT_NAMESPACE:-docker.io}"
CHECK_CACHE_DIGEST="${OCI_REGISTRY_CHECK_CACHE_DIGEST:-false}"
RUST_LOG_VALUE="${OCI_REGISTRY_RUST_LOG:-info}"
EXPECTED_SHA256="${OCI_REGISTRY_SHA256:-}"
LOCAL_BINARY="${OCI_REGISTRY_BINARY:-}"
FORCE_CONFIG=0

TMP_BIN=""
cleanup() { [ -n "${TMP_BIN}" ] && rm -f "${TMP_BIN}" || true; }
trap cleanup EXIT

if [ -t 1 ]; then
  C_INFO=$'\033[1;34m'; C_OK=$'\033[1;32m'; C_WARN=$'\033[1;33m'; C_ERR=$'\033[1;31m'; C_OFF=$'\033[0m'
else
  C_INFO=""; C_OK=""; C_WARN=""; C_ERR=""; C_OFF=""
fi
info() { printf '%s==>%s %s\n' "${C_INFO}" "${C_OFF}" "$*"; }
ok()   { printf '%s  ok%s %s\n' "${C_OK}" "${C_OFF}" "$*"; }
warn() { printf '%swarn%s %s\n' "${C_WARN}" "${C_OFF}" "$*" >&2; }
die()  { printf '%serr %s %s\n' "${C_ERR}" "${C_OFF}" "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
Usage: install.sh [options]

Installs oci-registry as a systemd service with recommended defaults.

Options:
  --version <tag>      release tag to install (default: latest)
  --listen <addr>      listen address, host:port (default: 0.0.0.0:5000)
  --force-config       overwrite an existing oci-registry.env
  -h, --help           show this help

Environment overrides:
  OCI_REGISTRY_VERSION             release tag to install
  OCI_REGISTRY_LISTEN              listen address
  OCI_REGISTRY_DEFAULT_NAMESPACE   namespace for clients without ns (default: docker.io)
  OCI_REGISTRY_CHECK_CACHE_DIGEST  validate cached blob digests (default: false)
  OCI_REGISTRY_RUST_LOG            tracing filter for logs (default: info)
  OCI_REGISTRY_SHA256              expected sha256 of the binary
  OCI_REGISTRY_BINARY              install a local binary instead of downloading
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)      [ "$#" -ge 2 ] || die "--version needs a value"; VERSION="$2"; shift 2 ;;
    --version=*)    VERSION="${1#*=}"; shift ;;
    --listen)       [ "$#" -ge 2 ] || die "--listen needs a value"; LISTEN="$2"; shift 2 ;;
    --listen=*)     LISTEN="${1#*=}"; shift ;;
    --force-config) FORCE_CONFIG=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    *)              die "unknown argument: $1 (try --help)" ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  die "must be run as root; e.g. curl -fsSL <url> | sudo bash"
fi

validate_value() {
  local name="$1" value="$2"
  case "${value}" in
    *[[:cntrl:]]*) die "${name} contains control characters" ;;
  esac
  [ -n "${value}" ] || die "${name} must not be empty"
}
validate_value "listen address" "${LISTEN}"
validate_value "default namespace" "${DEFAULT_NAMESPACE}"
validate_value "check-cache-digest" "${CHECK_CACHE_DIGEST}"
validate_value "rust log" "${RUST_LOG_VALUE}"
if [ "${VERSION}" != "latest" ]; then
  case "${VERSION}" in
    v*) ;;
    *) VERSION="v${VERSION}" ;;
  esac
  case "${VERSION}" in
    *[[:cntrl:]]*) die "version contains control characters" ;;
  esac
fi

case "$(uname -m)" in
  x86_64|amd64) ;;
  *) die "unsupported architecture '$(uname -m)'; only amd64 binaries are published" ;;
esac

[ -d /run/systemd/system ] || die "systemd does not appear to be running on this host"
command -v systemctl >/dev/null 2>&1 || die "systemctl not found"

DL_TOOL=""
if command -v curl >/dev/null 2>&1; then
  DL_TOOL="curl"
elif command -v wget >/dev/null 2>&1; then
  DL_TOOL="wget"
elif [ -z "${LOCAL_BINARY}" ]; then
  die "need curl or wget to download the release asset"
fi

fetch() { # fetch <url> <output>
  case "${DL_TOOL}" in
    curl) curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 -o "$2" "$1" ;;
    wget) wget -q -O "$2" "$1" ;;
    *) return 1 ;;
  esac
}

resolve_latest_tag() {
  local tag=""
  # Follow the /releases/latest redirect first: it avoids the 60 req/h
  # unauthenticated GitHub API limit.
  if [ "${DL_TOOL}" = "curl" ]; then
    tag="$(curl -fsSL -o /dev/null -w '%{url_effective}' \
      "https://github.com/${REPO}/releases/latest" 2>/dev/null \
      | sed -E 's#.*/tag/##' || true)"
  fi
  if ! printf '%s' "${tag}" | grep -qE '^v[0-9]'; then
    tag="$(fetch "https://api.github.com/repos/${REPO}/releases/latest" /dev/stdout 2>/dev/null \
      | grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"[^"]+"' \
      | head -n1 | sed -E 's/.*"([^"]+)"$/\1/' || true)"
  fi
  printf '%s' "${tag}"
}

if [ "${VERSION}" = "latest" ] && [ -z "${LOCAL_BINARY}" ]; then
  resolved="$(resolve_latest_tag)"
  if printf '%s' "${resolved}" | grep -qE '^v[0-9]'; then
    VERSION="${resolved}"
    info "Resolved latest release: ${VERSION}"
  else
    VERSION="${PINNED_VERSION}"
    warn "could not resolve latest release; falling back to ${VERSION}"
  fi
fi

if [ -n "${LOCAL_BINARY}" ]; then
  [ -f "${LOCAL_BINARY}" ] || die "OCI_REGISTRY_BINARY not found: ${LOCAL_BINARY}"
  info "Using local binary ${LOCAL_BINARY}"
  TMP_BIN="$(mktemp /tmp/oci-registry.XXXXXX)"
  cp "${LOCAL_BINARY}" "${TMP_BIN}"
else
  asset_url="https://github.com/${REPO}/releases/download/${VERSION}/${ASSET}"
  info "Downloading ${ASSET} ${VERSION} from GitHub"
  TMP_BIN="$(mktemp /tmp/oci-registry.XXXXXX)"
  fetch "${asset_url}" "${TMP_BIN}" || die "download failed: ${asset_url}"
fi
chmod 0755 "${TMP_BIN}"

if [ -z "${EXPECTED_SHA256}" ] && [ -z "${LOCAL_BINARY}" ] && [ -n "${DL_TOOL}" ]; then
  release_json="$(fetch "https://api.github.com/repos/${REPO}/releases/tags/${VERSION}" /dev/stdout 2>/dev/null || true)"
  if [ -n "${release_json}" ]; then
    # The release intentionally carries a single asset, whose digest is the only
    # sha256 digest in the payload.
    EXPECTED_SHA256="$(printf '%s' "${release_json}" \
      | tr -d '\n' \
      | grep -oE '"digest"[[:space:]]*:[[:space:]]*"sha256:[0-9a-f]{64}"' \
      | head -n1 \
      | sed -E 's/.*"(sha256:[0-9a-f]{64})".*/\1/' || true)"
  fi
fi
if [ -n "${EXPECTED_SHA256}" ]; then
  case "${EXPECTED_SHA256}" in
    sha256:*) ;;
    *) EXPECTED_SHA256="sha256:${EXPECTED_SHA256}" ;;
  esac
  command -v sha256sum >/dev/null 2>&1 || die "sha256sum not found; cannot verify download"
  actual_sha256="sha256:$(sha256sum "${TMP_BIN}" | awk '{print $1}')"
  if [ "${actual_sha256}" != "${EXPECTED_SHA256}" ]; then
    die "checksum mismatch: expected ${EXPECTED_SHA256}, got ${actual_sha256}"
  fi
  ok "checksum verified (${EXPECTED_SHA256})"
else
  warn "could not obtain a checksum for ${VERSION}; skipping verification"
fi

"${TMP_BIN}" --help >/dev/null 2>&1 || die "downloaded binary failed to execute (wrong arch or incompatible glibc?)"

info "Installing binary to ${BIN}"
install -d -m 0755 "$(dirname "${BIN}")"
install -m 0755 "${TMP_BIN}" "${BIN}.new"
mv -f "${BIN}.new" "${BIN}"
ok "binary installed"

if ! getent group "${SERVICE_GROUP}" >/dev/null 2>&1; then
  info "Creating system group ${SERVICE_GROUP}"
  groupadd --system "${SERVICE_GROUP}"
fi
if ! id -u "${SERVICE_USER}" >/dev/null 2>&1; then
  info "Creating system user ${SERVICE_USER}"
  useradd --system --gid "${SERVICE_GROUP}" --home-dir "${DATA_DIR}" \
    --no-create-home --shell /usr/sbin/nologin "${SERVICE_USER}"
fi

install -d -m 0750 -o root -g "${SERVICE_GROUP}" "${CONFIG_DIR}"
if [ -f "${ENV_FILE}" ] && [ "${FORCE_CONFIG}" -eq 0 ]; then
  info "Keeping existing ${ENV_FILE} (use --force-config to overwrite)"
else
  info "Writing ${ENV_FILE}"
  {
    printf '%s\n' \
      "# oci-registry configuration - generated by install.sh" \
      "# Apply changes with: systemctl restart ${SERVICE_NAME}" \
      "" \
      "# Address to listen on (host:port, or unix:/path/to.sock)" \
      "LISTEN=${LISTEN}" \
      "" \
      "# Namespace used for requests that do not specify one (Docker clients)." \
      "# Docker Hub is mirrored by default." \
      "DEFAULT_NAMESPACE=${DEFAULT_NAMESPACE}" \
      "" \
      "# Filesystem storage root for the pull-through cache" \
      "FILESYSTEM_ROOT=${DATA_DIR}" \
      "" \
      "# Validate cached blob digests when reading (slower reads, self-healing)" \
      "CHECK_CACHE_DIGEST=${CHECK_CACHE_DIGEST}" \
      "" \
      "# Log filtering (tracing EnvFilter syntax)" \
      "RUST_LOG=${RUST_LOG_VALUE}" \
      "" \
      "# Optional upstream configuration (YAML list); when unset only Docker Hub" \
      "# is configured.  See the README for the schema." \
      "#UPSTREAM_CONFIG_FILE=${CONFIG_DIR}/upstreams.yaml" \
      "" \
      "# Optional upstream credentials as JSON, e.g." \
      "#UPSTREAM_CREDENTIALS={\"docker.io\":{\"username\":\"user\",\"password\":\"pass\"}}"
  } > "${ENV_FILE}"
  chown root:"${SERVICE_GROUP}" "${ENV_FILE}"
  chmod 0640 "${ENV_FILE}"
  ok "configuration written"
fi

info "Writing ${UNIT_FILE}"
cat > "${UNIT_FILE}" <<'EOF'
[Unit]
Description=oci-registry (OCI pull-through cache / mirror)
Documentation=https://github.com/cloudexts/oci-registry
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=oci-registry
Group=oci-registry
EnvironmentFile=/etc/oci-registry/oci-registry.env
ExecStart=/usr/local/bin/oci-registry filesystem
Restart=on-failure
RestartSec=5s
TimeoutStopSec=30s
LimitNOFILE=1048576
UMask=0027

# Persistent cache directory, owned by the service user.
StateDirectory=oci-registry
StateDirectoryMode=0750

# Hardening
NoNewPrivileges=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectSystem=strict
ProtectHome=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
ProtectProc=invisible
ProcSubset=pid
RestrictSUIDSGID=yes
RestrictNamespaces=yes
RestrictRealtime=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallErrorNumber=EPERM
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
CapabilityBoundingSet=
AmbientCapabilities=
ReadWritePaths=/var/lib/oci-registry

[Install]
WantedBy=multi-user.target
EOF
chmod 0644 "${UNIT_FILE}"
systemctl daemon-reload
ok "unit written"

info "Enabling and starting ${SERVICE_NAME}"
systemctl enable "${SERVICE_NAME}.service" >/dev/null
systemctl restart "${SERVICE_NAME}.service"

health_host="127.0.0.1"
health_port=""
case "${LISTEN}" in
  unix:*) ;;
  \[*\]:*) health_port="${LISTEN##*\]:}" ;;
  *:*)     health_port="${LISTEN##*:}" ;;
esac
case "${health_port}" in
  ''|*[!0-9]*) health_url="" ;;
  *) health_url="http://${health_host}:${health_port}/" ;;
esac

if [ -n "${health_url}" ]; then
  info "Waiting for the service to answer on ${health_url}"
  healthy=0
  i=1
  while [ "${i}" -le 30 ]; do
    if command -v curl >/dev/null 2>&1; then
      if curl -fsS --max-time 2 -o /dev/null "${health_url}" 2>/dev/null; then healthy=1; break; fi
    else
      if wget -q -O /dev/null --timeout=2 "${health_url}" 2>/dev/null; then healthy=1; break; fi
    fi
    sleep 1
    i=$((i + 1))
  done
  if [ "${healthy}" -ne 1 ]; then
    warn "service did not become healthy; recent logs:"
    journalctl -u "${SERVICE_NAME}.service" --no-pager -n 40 >&2 || true
    die "installation failed health check"
  fi
  ok "service is answering liveness checks"
fi

if command -v curl >/dev/null 2>&1 && [ -n "${health_url}" ]; then
  api_code="$(curl -s --max-time 15 -o /dev/null -w '%{http_code}' "http://${health_host}:${health_port}/v2/" || true)"
  case "${api_code}" in
    200) ok "registry API check: GET /v2/ -> 200" ;;
    *)   warn "registry API check: GET /v2/ -> ${api_code:-no response} (upstream may be unreachable; the cache itself is running)" ;;
  esac
fi

cat <<EOF

${C_OK}oci-registry ${VERSION} is installed and running.${C_OFF}

  Service:      systemctl status ${SERVICE_NAME}
  Logs:         journalctl -u ${SERVICE_NAME} -f
  Binary:       ${BIN}
  Config:       ${ENV_FILE}
  Unit:         ${UNIT_FILE}
  Cache data:   ${DATA_DIR}
  Listening:    ${LISTEN}

Point clients at this host, e.g. Docker daemon.json:
  {
    "registry-mirrors": ["http://<this-host>:${LISTEN##*:}"]
  }

To uninstall:
  systemctl disable --now ${SERVICE_NAME}
  rm -f ${UNIT_FILE} && systemctl daemon-reload
  rm -rf ${BIN} ${CONFIG_DIR} ${DATA_DIR}
  userdel ${SERVICE_USER} && groupdel ${SERVICE_GROUP}

EOF
