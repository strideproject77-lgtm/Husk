# Husk build automation

Husk has two independent iOS package builders. Both build the real Xcode app and native dependencies from the checked-out `main` source; neither downloads a prebuilt/demo IPA.

## GitHub Actions

- Workflow: `.github/workflows/ios-build.yml`
- Runs on pushes to `main` and can be started from Actions → Husk iOS IPA Builder → Run workflow.
- Produces `build/Husk.ipa` and `build/Husk.tipa`, validates both ZIP archives, and uploads packages plus logs as a 14-day Actions artifact.
- The log snapshot uploader writes only under `.build-logs/github-actions/latest/` on `main`. The workflow ignores changes confined to `.build-logs/**`, preventing a log-upload loop.

## CodeMagic fallback

1. Connect `strideproject77-lgtm/Husk` in CodeMagic.
2. Select the repository's `codemagic.yaml`.
3. Add a secure environment variable named `HUSK_LOGS_GITHUB_TOKEN`, a fine-grained token limited to this repository with **Contents: Read and write**.
4. Select `main` and start `husk-ios` manually when GitHub Actions is queued or unavailable.
5. Download `Husk.ipa`, `Husk.tipa`, and the build transcript from CodeMagic artifacts.

CodeMagic is deliberately manual-start; it does not duplicate every GitHub push build.

## Latest log parts

Both builders use `scripts/publish_build_logs.py`. Logs are redacted before upload, split into parts of at most 4 MiB, and published with SHA-256 hashes and aggregate metadata. The uploader replaces only its own latest-run directory:

- `.build-logs/github-actions/latest/`
- `.build-logs/codemagic/latest/`

The files are committed to `main`; no log branch is created. Old part numbers are deleted in the same Git tree update. The uploader uses a non-force compare-and-swap update and retries if another commit reaches `main` during publication. If publishing fails, the build's normal downloadable artifacts remain available.

To reconstruct a log, concatenate `part-001.log`, `part-002.log`, and subsequent parts in numeric order. Verify each part and the aggregate against `metadata.json`.

## Important external build prerequisites

The repository's existing `scripts/ci_build.sh` is the source of truth and performs the actual dependency, QEMU, guest, pairing and IPA builds. It also creates the TrollStore `.tipa`. The current Husk package validation requires `libhuskps4.dylib`, which is built from the separate Bachata-S4 and husk-fex source trees using `scripts/build_ps4_ios.sh`. Those trees are not vendored in Husk. Until their authorized source trees are supplied to a runner and the PS4 layer is built, package validation will fail closed rather than produce an incomplete IPA. The optional Android 17 Kernarium runtime remains off by default (`HUSK_KERNARIUM=0`).

These workflows create unsigned/ad-hoc packages for the existing sideloading/TrollStore flow; they do not create an App Store-signed release.
