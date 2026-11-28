# AGENTS.md

## Project overview

`oci-registry` is an implementation of the OCI Registry spec with a filesystem
storage back-end.  It currently operates only as a pull-through cache (a mirror);
push support is not implemented.

This GitHub repository is a mirror.  Project management happens in the main
[GitLab repo][gitlab].  The release workflow in this repository is kept here as
the source of GitHub release artifacts.

## Project layout

* `src/` - application source: `api`, `image`, `storage`, `upstream`, `util`
* `benches/` - benchmarks
* `testdata/` - test fixtures
* `tools/` - auxiliary tooling
* `install.sh` - systemd installer used by the one-line install

## Build and test

```bash
cargo build --release --locked
cargo test
cargo fmt --check
cargo clippy --all-targets
```

## Release process

1. Bump `version` in `Cargo.toml`; run `cargo build --release --locked` so
   `Cargo.lock` is consistent.
2. Bump the default `VERSION` in `install.sh` to the new tag (it is pinned,
   not dynamic).
3. Validate: `cargo fmt --check`, `cargo clippy --all-targets`, `cargo test`,
   `cargo build --release --locked`.
4. Commit the version bump to `main` and push.
5. Create an ANNOTATED tag: `git tag -a vX.Y.Z -m "vX.Y.Z"`, then
   `git push origin vX.Y.Z`.  Lightweight tags are rejected by CI.
6. CI (`.github/workflows/release.yml`) verifies the tag is annotated, builds
   `target/release/oci-registry`, and creates a GitHub release with exactly one
   asset named `oci-registry` (Linux amd64, glibc, dynamically linked).
7. Manual fallback:
   `gh release create vX.Y.Z target/release/oci-registry --verify-tag --title vX.Y.Z --generate-notes`.

The release artifact contract: exactly one asset, `oci-registry`.  CI uploads
no additional assets.

[gitlab]: https://gitlab.cronce.io/foss/oci-registry
