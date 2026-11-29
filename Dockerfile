# syntax=docker/dockerfile:1

# Single Dockerfile for both x86-64 and arm64.  The builder stage always runs
# natively on the build host ($BUILDPLATFORM) and cross-compiles the requested
# target architecture, so no qemu is required to produce arm64 images on an
# amd64 host.
#
# Build one or both architectures:
#   docker buildx build --platform linux/amd64 -t oci-registry:amd64 .
#   docker buildx build --platform linux/arm64 -t oci-registry:arm64 .
#   docker buildx build --platform linux/amd64,linux/arm64 -t oci-registry --push .
FROM --platform=$BUILDPLATFORM rust:1.76-bookworm AS builder

# BuildKit provides TARGETARCH automatically (amd64 or arm64).
ARG TARGETARCH

# Install the arm64 cross toolchain when targeting arm64 from an x86-64 host.
RUN if [ "${TARGETARCH}" = "arm64" ]; then \
		apt-get update \
		&& apt-get install -y --no-install-recommends \
			gcc-aarch64-linux-gnu \
			libc6-dev-arm64-cross \
		&& rm -rf /var/lib/apt/lists/* \
		&& rustup target add aarch64-unknown-linux-gnu; \
	fi

ENV CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc

WORKDIR /repo

# Compile dependencies in their own layer so they are only rebuilt when the
# manifests change.
COPY Cargo.toml Cargo.lock /repo/
COPY dkregistry/Cargo.toml /repo/dkregistry/
COPY dkregistry/src /repo/dkregistry/src
COPY benches /repo/benches
RUN \
	target_flag=""; \
	if [ "${TARGETARCH}" = "arm64" ]; then target_flag="--target aarch64-unknown-linux-gnu"; fi; \
	mkdir -pv /repo/src \
	&& echo 'fn main() {}' > /repo/src/main.rs \
	&& cargo build --release --locked ${target_flag} \
	&& rm -Rvf /repo/src

COPY src /repo/src

# Build the real application, strip it, and stage the binary at a fixed path so
# the final stage does not need to know the target triple.
RUN \
	set -eu; \
	if [ "${TARGETARCH}" = "arm64" ]; then \
		target_flag="--target aarch64-unknown-linux-gnu"; \
		release_dir=/repo/target/aarch64-unknown-linux-gnu/release; \
		strip_cmd=aarch64-linux-gnu-strip; \
	else \
		target_flag=""; \
		release_dir=/repo/target/release; \
		strip_cmd=strip; \
	fi; \
	touch src/main.rs; \
	cargo build --release --locked ${target_flag}; \
	"${strip_cmd}" "${release_dir}/oci-registry"; \
	mkdir -pv /out; \
	cp "${release_dir}/oci-registry" /out/oci-registry

FROM gcr.io/distroless/cc-debian12
COPY --from=builder /out/oci-registry /usr/local/bin/oci-registry
EXPOSE 80
ENV \
	PORT=80 \
	RUST_LOG=info,actix-web=debug
ENTRYPOINT ["/usr/local/bin/oci-registry"]
