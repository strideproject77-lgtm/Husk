# Husk build automation

Husk has two independent iOS package builders. Both build the real Xcode app and native dependencies from the checked-out `main` source; neither downloads a prebuilt/demo IPA.

## GitHub Actions

- Workflow: `.github/workflows/ios-build.yml`
- Runs on pushes to `main` and can be started from Actions → Husk iOS IPA Builder → Run workflow.
- Produces `build/Husk.ipa` and `build/Husk.tipa`, validates both ZIP archives, and uploads packages plus logs as a 14-day Actions artifact.
- GitHub Actions logs remain in the Actions artifact. The GitHub Actions workflow does not publish its logs to the CodeMagic branch.

## CodeMagic fallback

1. Connect `strideproject77-lgtm/Husk` in CodeMagic and select the repository's `codemagic.yaml`.
2. Add a secure environment variable named `HUSK_LOGS_GITHUB_TOKEN`. Use a fine-grained token restricted to this repository with **Contents: Read and write** permission.
3. Select source branch `main` and start `husk-ios` whenever needed. Each CodeMagic workflow invocation is archived independently.
4. Download `Husk.ipa`, `Husk.tipa`, and the CodeMagic build transcript from CodeMagic artifacts.

The CodeMagic workflow is the manually started fallback builder. Every build that reaches CodeMagic's publishing phase runs the log uploader, including builds that fail during dependency installation, tests, compilation, or package validation. CodeMagic documents that publishing scripts run regardless of build status, except when a build is canceled or times out: [Codemagic YAML publishing scripts](https://docs.codemagic.io/yaml-publishing/post-publish/).

## CodeMagic log branch

Only CodeMagic logs are committed to the dedicated `husk-codemagic-logs` branch. The source build always checks out `main`; the log branch is only a destination for build transcripts.

The three build stages append their console output to `build/logs/codemagic-build.log`. The final uploader runs under `publishing.scripts`, not as a shell trap inside the build step. This is important: it still runs when an earlier CodeMagic script step fails.

Each CodeMagic run is stored in its own immutable directory:

- `.build-logs/codemagic/builds/BUILD_ID/metadata.json`
- `.build-logs/codemagic/builds/BUILD_ID/part-001.log` (and further parts when required)
- `.build-logs/codemagic/latest.json` points to the most recently published run.

Logs are redacted before upload, split into parts of at most 4 MiB, and recorded with per-part and aggregate SHA-256 hashes. Older build directories are retained. The uploader uses a non-force compare-and-swap update and retries if another log commit reaches the branch during publication. A failed upload is reported by the CodeMagic publishing step; the original CodeMagic artifacts remain available.

To reconstruct a log, concatenate its `part-001.log`, `part-002.log`, and subsequent parts in numeric order. Verify each part and the aggregate against that run's `metadata.json`.

## Required CodeMagic secret

Set `HUSK_LOGS_GITHUB_TOKEN` in CodeMagic's secure environment-variable settings. Do not put the token in `codemagic.yaml`, source code, build logs, or chat. The token needs repository Contents read/write permission so the publisher can append commits to `husk-codemagic-logs`.

## Important external build prerequisites

The repository's existing `scripts/ci_build.sh` is the source of truth and performs the actual dependency, QEMU, guest, pairing and IPA builds. It also creates the TrollStore `.tipa`. The current Husk package validation requires `libhuskps4.dylib`, which is built from the separate Bachata-S4 and husk-fex source trees using `scripts/build_ps4_ios.sh`. Those trees are not vendored in Husk. Until their authorized source trees are supplied to a runner and the PS4 layer is built, package validation will fail closed rather than produce an incomplete IPA. The optional Android 17 Kernarium runtime remains off by default (`HUSK_KERNARIUM=0`).

These workflows create unsigned/ad-hoc packages for the existing sideloading/TrollStore flow; they do not create an App Store-signed release.
