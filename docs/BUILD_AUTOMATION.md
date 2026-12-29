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

The CodeMagic workflow is the manually started fallback builder. Its shell EXIT trap runs the log uploader after success or ordinary script failure. A canceled or hard-timed-out build cannot guarantee the trap will run. Before installing large native dependencies, the workflow tests the publisher and performs a Git push dry-run against the log branch; the dry-run does not update the remote ref.

## CodeMagic log branch

Only CodeMagic logs are committed to the dedicated `husk-codemagic-logs` branch. The source build always checks out `main`; the log branch is only a destination for build transcripts.

The build transcript and stage-specific logs are collected under `build/logs/`. The uploader is invoked by the build script's EXIT trap, so it runs after ordinary build failures as well as successful builds.

Each CodeMagic run is stored in its own immutable directory:

- `.build-logs/codemagic/builds/BUILD_ID/metadata.json`
- `.build-logs/codemagic/builds/BUILD_ID/part-001.log` (and further parts when required)
- `.build-logs/codemagic/latest.json` points to the most recently published run.

Logs are redacted before upload, split into parts of at most 4 MiB, and recorded with per-part and aggregate SHA-256 hashes. Older build directories are retained. The uploader uses a non-force compare-and-swap update and retries if another log commit reaches the branch during publication. A failed upload is reported by the CodeMagic publishing step; the original CodeMagic artifacts remain available.

To reconstruct a log, concatenate its `part-001.log`, `part-002.log`, and subsequent parts in numeric order. Verify each part and the aggregate against that run's `metadata.json`.

## Required CodeMagic secret

Set `HUSK_LOGS_GITHUB_TOKEN` in CodeMagic's secure environment-variable settings. Do not put the token in `codemagic.yaml`, source code, build logs, or chat. The token needs repository Contents read/write permission so the publisher can append commits to `husk-codemagic-logs`.

## Important external build prerequisites

The repository's `scripts/ci_build.sh` is the source of truth and builds the real dependency stack, PS4 module, QEMU, guest, pairing runtime, IPA and TrollStore `.tipa`. Before the expensive QEMU/ANGLE stages, it fetches the pinned public AetherPS4 `husk` core and `fex-snapshot` source revisions, initializes the core's pinned submodules, verifies that the console ABI header is byte-identical to Husk's, builds FEXCore, and produces `libhuskps4.dylib`. The source pins can be overridden with `PS4_CORE_REPOSITORY`, `PS4_FEX_REPOSITORY`, `BACHATA_REF`, `HUSK_FEX_REF`, `BACHATA_COMMIT`, and `HUSK_FEX_COMMIT`; the default build is reproducible and does not depend on a developer's local Mac paths. The optional Android 17 Kernarium runtime remains off by default (`HUSK_KERNARIUM=0`).

These workflows create unsigned/ad-hoc packages for the existing sideloading/TrollStore flow; they do not create an App Store-signed release.
