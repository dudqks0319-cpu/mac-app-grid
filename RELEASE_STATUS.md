# MacAppGrid release status

Updated: 2026-08-11 Asia/Seoul
Verdict: **LOCAL PROVENANCE P0 RESOLVED / PUBLIC BETA NO-GO**

Canonical machine ledger: [`release-ledger.yaml`](release-ledger.yaml)
Execution plan: [`.omx/plans/2026-08-11-portfolio-execution.md`](.omx/plans/2026-08-11-portfolio-execution.md)
Provenance deep pass: [`.omx/plans/2026-08-11-exact-sha-manifest-deep-pass.md`](.omx/plans/2026-08-11-exact-sha-manifest-deep-pass.md)

## Source identity

- Starting source was clean `main@632620198093e695adfd68f34f00254aa1a60919`, equal to local `origin/main`.
- Primary `HEAD` remains `6326201`, while the working tree now contains uncommitted provenance implementation, focused tests, CI/release documentation, and evidence-only ledger/plan changes. No primary commit was created.
- Public product identity is `MacAppGrid`; `LaunchPadReborn` remains a local/legacy folder name.
- Existing ignored `release/MacAppGrid-0.1.0-beta.1.dmg` is a historical unsigned artifact, not an exact-SHA public candidate.

## Existing artifact

| Field | Observation |
| --- | --- |
| Modified | 2026-05-20 19:03:37 +0900 |
| DMG SHA256 | `7fb1c12d1644dd3f6d73e8dc7bf95af22df4e731c1e0799411e50fb347aa7384` |
| App binary SHA256 | `0881cb75fa873e402f16c176b1f87afcf6b74317e97ff2167cd8596ead78c11a` |
| Identity | `MacAppGrid`, `com.dudqks0319.MacAppGrid`, `0.1.0-beta.1`, minimum macOS `14.0`, arm64 |
| Trust | linker ad-hoc signature, no TeamIdentifier, no notarization evidence |
| Provenance | no embedded git SHA/manifest; exact-SHA origin is unproven |

The old artifact and ignored release build cache shared a binary hash at observation time, but the fresh current-toolchain build differs. Toolchain and DMG metadata can change hashes, so neither fact proves that the old DMG was produced from `6326201`.

## Fresh exact-SHA local evidence

The tracked baseline was exported to `/tmp/macappgrid-gate.tKyve1/source`; source tar SHA256 is `154b9d8ea354f4f143d86997a93ccd73f4c648f594bafea25b9302e84d08b84f`. The repository's ignored `release/` was not overwritten.

| Check | Result |
| --- | --- |
| `swift build` | PASS |
| `swift test` | PASS — 12 tests, 0 failures |
| Xcode macOS build | HOLD — Xcode 26.6 build-service external-tool probe hang reproduced twice; direct clang/swiftc/ld probes PASS |
| Unsigned release package | PASS for local integrity only — `App signed: 0`, `DMG notarized: 0` |
| Fresh DMG SHA256 | `59c02cfd1a4b25a3b1bbb63e624bc5c6d490fec4e30ef7ea37af898778497e89` |
| Fresh app binary SHA256 | `d5192870aa149015469d9f20be99120e58e413c3b737737ce094a9ec6ca101d5` |
| Checksum/image/plist | PASS — `shasum -c`, `hdiutil verify`, `plutil -lint` |
| Strict codesign | EXPECTED FAIL — unsigned bundle resources are not sealed by the executable's linker ad-hoc signature |
| Gatekeeper | NOT PASS — no Developer ID/notarization trust |
| Strict missing-credential path | PASS — fails closed before packaging |
| Original ignored artifact | PASS preserved — hashes unchanged |

The Xcode result is not a source compile failure, but it is also not a PASS. SwiftPM build/test/package PASS must remain separate from this Xcode environment gate.

Workspace release harness result is `ATTENTION` in report-only mode and expected `FAIL` in strict mode because `public_license`, `app_icon_assets`, and `developer_id_notarization` remain open P0 blockers. `exact_sha_manifest` is now resolved in the local implementation ledger. The strict failure is the intended public-release gate, not a local test regression.

## Exact-SHA provenance deep pass

The provenance implementation is locally resolved. It has not been committed to the primary branch, so the final public candidate must rerun from its future clean candidate SHA.

- Embedded manifest: `MacAppGrid.app/Contents/Resources/BuildProvenance.plist` records exact SHA, version, bundle id, UTC build timestamp, dirty policy, packaging mode, payload binary digest, and Info.plist digest.
- Detached receipt: binds the packaged binary, Info.plist, embedded manifest, and final DMG SHA256. The final DMG digest remains detached because embedding its own digest would be self-referential.
- Dirty policy: all product-relevant tracked/untracked paths fail closed. Only `.omx/**`, `release-ledger.yaml`, and `RELEASE_STATUS.md` are evidence-only exclusions; no dirty bypass flag exists.
- Negative tests: invalid signed mode/version, stale SHA, product dirt, binary/plist/manifest/DMG/checksum mutation all fail closed; evidence-only dirt passes.
- Task-specific validation SHA: `3b1b25e658d9b077e89dd5bed56a840795caed30` in an isolated `/tmp` repo only; not a public candidate commit.
- Task-specific output: `/tmp/macappgrid-deep-pass.6OhdPk/artifacts-final`.
- Fresh DMG SHA256: `d957f7e601e316805154e3b293e1b25a352921ec3b904dbd0747300c27437bb1`.
- Fresh manifest SHA256: `d5c7a9875b60eaf11afd7259e2ab5ffcd5b7c184f3aae1e750ed5ae2d085867e`.
- Fresh receipt SHA256: `7396ef97edf5441cfab3b11f0c956b4299c2f87a68b23f059fbbe8a7da0092e7`.
- `swift test` 12/12, `swift build`, focused tests, checksum, `hdiutil verify`, plist lint, detached verifier, and read-only DMG manifest inspection: PASS.
- Original ignored DMG and binary hashes remain unchanged.

## Public beta gates

| Gate | State | Owner / due gate |
| --- | --- | --- |
| Name/bundle id | PARTIAL — name consistent; bundle id ownership not confirmed | Product / before candidate freeze |
| License/copyright | NO-GO — no tracked LICENSE/COPYING/NOTICE | Product/legal / before public artifact |
| App icon/assets | NO-GO — no bundled app icon/resource | Design/product / before public artifact |
| macOS 14/15/26 | HOLD — only macOS 26.2 build/test environment observed | QA / before public beta |
| Keyboard/VoiceOver/focus | HOLD — partial source support, no fresh manual/AX evidence | QA accessibility / before public beta |
| Exact-SHA manifest/receipt | LOCAL RESOLVED — future clean candidate SHA rerun still required | FullStackDev / before signed candidate |
| Developer ID/notarization | BLOCKED-EXTERNAL — intentionally not authorized | Release owner / before public upload |
| GitHub Release/Store/Production | NOT TESTED — no external mutation authorized | Release owner / after all prior gates |

## Security and cost gate

- Common hardcoded token/private-key literal scan: bounded local PASS; signing environment must be rescanned separately.
- AuthN/AuthZ: N/A for this local, accountless app; reconsider before adding a service/updater.
- Input validation: LOCAL PASS for current provenance scope. Version/SHA/dirty/output/digest validation and negative tests pass.
- Dependencies: PASS for current scope; no external SwiftPM dependency or `Package.resolved`.
- Privacy: LOCAL PASS candidate; no network API/telemetry found in product source and privacy docs state local storage.
- Abuse/cost: N/A for current no-network/no-metered design; remote features require quotas, budgets, replay controls and negative tests before launch.
- Receipt authenticity: the current receipt proves local integrity, not publisher authenticity. A trusted signed release channel remains required.
- CI supply chain: existing job-wide `contents: write` scope and tag-based action pins require security owner review before public release.

No signing, notarization, upload, tag, primary-repository commit, push, deploy, provider write, device change, or account credential action was performed. The only commit was the disclosed validation-only snapshot inside `/tmp`.
