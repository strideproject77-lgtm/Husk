# Husk iOS builders

Husk has two independent, real-source IPA builders. Both invoke the existing
scripts/ci_build.sh pipeline; neither substitutes a placeholder app or skips
the native runtime dependencies.

## GitHub Actions (primary)

- Workflow: .github/workflows/ipa-builder.yml
- Branch: main only
- Triggers: pushes to main and manual workflow_dispatch
- Runner: macOS 26 with Xcode/iOS SDK, Homebrew native tools and stable Rust
- Outputs: build/ci/Husk.ipa and build/ci/Husk.tipa
- Logs/artifacts: GitHub Actions artifact named Husk-iOS-Artifacts-<run>
- Log branch: husk-build-logs, replaced with redacted log chunks no larger than 5 MiB

The workflow has contents: write permission so its built-in GITHUB_TOKEN can
publish the diagnostic log branch. It does not need a personal access token.

## Codemagic (manual fallback)

- Configuration: codemagic.yaml, workflow husk-ios
- Start it manually from Codemagic when GitHub Actions is queued or unavailable.
- Machine: mac_mini_m2; maximum configured build duration: 120 minutes.
- Outputs: the same IPA and TIPA, plus the same build diagnostics.
- Cache: Cargo, downloaded source archives, native dependency build trees, guest
  image and Rust pairing target.

Create a Codemagic environment variable group named husk-ios and add
HUSK_LOGS_GITHUB_TOKEN as a secret with permission to push to this repository.
The build still completes and keeps downloadable Codemagic artifacts if this
secret is absent; only publishing the convenience log branch is skipped.

## Logs

scripts/publish_build_logs.py redacts common credential formats and secret
environment values, combines the build logs, and splits them into 5 MiB parts.
The husk-build-logs branch is a replaceable diagnostics snapshot, not a
development branch. Source code and implementation work stay on main.

## Build behavior

Both builders call the existing full pipeline:

    ./scripts/ci_build.sh <output-ipa>

That script fetches and compiles Husk's native dependencies, QEMU, ANGLE,
virglrenderer, MoltenVK, the guest image and pairing library, then invokes
package_ipa.sh for both the standard IPA and TrollStore TIPA. The packaging
script validates the bundle, executable, embedded libraries, firmware and
entitlements and refuses to package a stale app after a failed Xcode build.

GitHub Actions has a six-hour job timeout. Codemagic is configured for its
120-minute maximum; a clean first build may be close to or exceed that limit.
Cached subsequent builds should be faster, but actual duration must be
confirmed in provider logs.
