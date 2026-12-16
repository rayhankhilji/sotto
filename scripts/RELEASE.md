# Releasing Sotto

`.github/workflows/release.yml` runs on a pushed `v*` tag (for example `v0.1.0`) and nothing else.

1. **Gate** (Ubuntu): typecheck and test (TypeScript, and `cargo test` for the engine).
2. **App** (macOS 26, once per architecture): `cargo build --release --target aarch64-apple-darwin|x86_64-apple-darwin`
   builds the engine (`apps/engine`), kept as `sotto-darwin-arm64` / `sotto-darwin-x64`; `swift build -c release
   --arch arm64|x86_64`, then the mac agent's `apps/mac/scripts/bundle.sh` assembles `Sotto.app` with that engine
   at `Contents/Helpers/sotto`.
   With the Apple secrets it is re-signed with Developer ID (hardened runtime, timestamp, the bundler's
   entitlements kept), packed into `Sotto-AppleSilicon.dmg` / `Sotto-Intel.dmg`, signed, notarized and stapled.
   Without them the app stays ad hoc signed, the DMGs are still built, and the run says so in a notice.
3. **Publish**: a GitHub release on this repo with both DMGs, both CLI binaries and `SHA256SUMS`. When
   `SOTTO_APP_RELEASE_TOKEN` exists, the same DMGs go to a release on `rayhankhilji/sotto-app`, which the site's
   download links point at (`/releases/latest/download/Sotto-AppleSilicon.dmg` and `…/Sotto-Intel.dmg`).

To cut a release (someone with push rights, when it's time):

```bash
git tag -a v0.1.0 -m "Sotto 0.1.0"
git push origin v0.1.0
```

## Secrets

Add these under the repo's Settings → Secrets and variables → Actions. Every one is optional; each missing
group skips its step with a notice.

| Secret                        | What                                                                                                                                       |
| ----------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `APPLE_CERTIFICATE_P12`       | Your **Developer ID Application** certificate and private key, exported from Keychain Access as .p12, then `base64 -i cert.p12 \| pbcopy`. |
| `APPLE_CERTIFICATE_PASSWORD`  | The password you set when exporting the .p12.                                                                                              |
| `APPLE_SIGNING_IDENTITY`      | The identity name, e.g. `Developer ID Application: Your Name (TEAMID1234)` (`security find-identity -v -p codesigning`).                   |
| `APPLE_ID`                    | The Apple ID email of the developer account, for notarization.                                                                             |
| `APPLE_TEAM_ID`               | The 10-character team id (developer.apple.com → Membership).                                                                               |
| `APPLE_APP_SPECIFIC_PASSWORD` | An app-specific password for that Apple ID (account.apple.com → Sign-In and Security).                                                     |
| `SOTTO_APP_RELEASE_TOKEN`     | A fine-grained personal access token with **Contents: read and write** on `rayhankhilji/sotto-app` only. Enables the mirror.               |

Signing needs the first three; notarization needs all six. Notarization failures fail the run and attach
Apple's log excerpt as an annotation.

## Mirroring by hand

If a release was made before the token existed, mirror it from a Mac or any machine with `gh` logged in as an
account that can write to `rayhankhilji/sotto-app`:

```bash
TAG=v0.1.0
gh release download "$TAG" --repo rayhankhilji/sotto --pattern 'Sotto-*.dmg' --pattern SHA256SUMS --dir /tmp/sotto-$TAG
gh release create "$TAG" --repo rayhankhilji/sotto-app --title "Sotto ${TAG#v}" \
  --notes "Apple silicon: Sotto-AppleSilicon.dmg · Intel: Sotto-Intel.dmg · macOS 26 or later" \
  /tmp/sotto-$TAG/Sotto-AppleSilicon.dmg /tmp/sotto-$TAG/Sotto-Intel.dmg /tmp/sotto-$TAG/SHA256SUMS
```

The asset names must stay exactly `Sotto-AppleSilicon.dmg` and `Sotto-Intel.dmg`; the site links to them.
