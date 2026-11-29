# AGENTS.md

## Project overview

`oci-registry` is an implementation of the OCI Registry spec with a filesystem
storage back-end.  It currently operates only as a pull-through cache (a mirror);
push support is not implemented.

This repository is hosted on GitHub.  The release workflow here produces the
GitHub release artifacts.

## Project layout

* `src/` - application source: `api`, `image`, `storage`, `upstream`, `util`
* `dkregistry/` - vendored `dkregistry` crate (Cargo workspace member); see its
  README for the upstream commit and license notes
* `benches/` - benchmarks
* `testdata/` - test fixtures
* `tools/` - auxiliary tooling
* `docs/` - client configuration guides: Docker, containerd, cri-o
* `install.sh` - systemd installer used by the one-line install
* `Dockerfile` - single multi-arch image definition (amd64 and arm64)
* `.github/workflows/release.yml` - GitHub release automation

## Build and test

```bash
cargo build --release --locked
cargo test
cargo fmt --check
cargo clippy --all-targets
```

Container images build with BuildKit from the single `Dockerfile`:

```bash
docker buildx build --platform linux/amd64,linux/arm64 -t registry.example.com/oci-registry --push .
```

## Release process

1. Bump `version` in the root `Cargo.toml`; run `cargo build --release --locked`
   so `Cargo.lock` is consistent.
2. `install.sh` installs the latest release by default and resolves it at run
   time; keep its `readonly PINNED_VERSION="vX.Y.Z"` fallback in sync with the
   new tag.  The fallback is only used when the latest release cannot be
   resolved.  `.github/workflows/release.yml` enforces that `Cargo.toml`,
   `PINNED_VERSION`, and the tag all match, and fails the release otherwise.
3. Validate: `cargo fmt --check`, `cargo clippy --all-targets`, `cargo test`,
   `cargo build --release --locked`.
4. Commit the version bump to `main` and push.
5. Create an ANNOTATED tag: `git tag -a vX.Y.Z -m "vX.Y.Z"`, then
   `git push origin vX.Y.Z`.  Lightweight tags are rejected by the GitHub
   release workflow.
6. GitHub Actions (`.github/workflows/release.yml`) verifies the tag is
   annotated, builds `target/release/oci-registry` for Linux amd64, and creates
   a GitHub release with exactly one asset named `oci-registry` (glibc,
   dynamically linked).
7. Manual fallback:
   `gh release create vX.Y.Z target/release/oci-registry --verify-tag --title vX.Y.Z --generate-notes`.

Container images are not built by CI.  Build and push them from the single
`Dockerfile` when needed (see Build and test).

The release artifact contract: exactly one GitHub release asset, `oci-registry`.
CI uploads no additional assets.
