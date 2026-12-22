# Releasing Sotto

`.github/workflows/release.yml` publishes on a pushed `v*` tag (for example `v0.1.0`). Started by hand (Actions ›
Release › Run workflow) it is a dry run: the same jobs, DMGs and checksums, but nothing is published; the
assets and the rendered release notes are kept for 7 days as the run's `release-assets` artifact.

1. **Gate** (Ubuntu): typecheck and test (TypeScript, and `cargo test` for the engine).
2. **App** (macOS 26, once per architecture): `cargo build --release --target aarch64-apple-darwin|x86_64-apple-darwin`
   builds the engine (`apps/engine`), kept as `sotto-darwin-arm64` / `sotto-darwin-x64`; `swift build -c release
   --arch arm64|x86_64`, then the mac agent's `apps/mac/scripts/bundle.sh` assembles `Sotto.app` with that engine
   at `Contents/Helpers/sotto`.
   With the Apple secrets it is re-signed with Developer ID (hardened runtime, timestamp, the bundler's
   entitlements kept), packed into `Sotto-AppleSilicon.dmg` / `Sotto-Intel.dmg`, signed, notarized and stapled.
   Without them the app stays ad hoc signed, the DMGs are still built, and the run says so in a notice.
3. **Publish**: a GitHub release on this repo with both DMGs, both CLI binaries and `SHA256SUMS`, its notes
   rendered from `scripts/release-notes.md` (which links to `docs/INSTALL.md`). When
   `SOTTO_APP_RELEASE_TOKEN` exists, the same DMGs go to a release on `rayhankhilji/sotto-app`, which the site's
   download links point at (`/releases/latest/download/Sotto-AppleSilicon.dmg` and `…/Sotto-Intel.dmg`).

To cut a release, follow [Going live](#going-live).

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
gh release view "$TAG" --repo rayhankhilji/sotto --json body --jq .body > /tmp/sotto-$TAG/NOTES.md
gh release create "$TAG" --repo rayhankhilji/sotto-app --title "Sotto ${TAG#v}" --notes-file /tmp/sotto-$TAG/NOTES.md \
  /tmp/sotto-$TAG/Sotto-AppleSilicon.dmg /tmp/sotto-$TAG/Sotto-Intel.dmg /tmp/sotto-$TAG/SHA256SUMS
```

The asset names must stay exactly `Sotto-AppleSilicon.dmg` and `Sotto-Intel.dmg`; the site links to them.

## Going live

Run these from a clone of this repo with `gh` logged in as the owner. `v0.1.0` and `main` are examples: use the
version you're releasing and the branch you release from. The workflow file has to be on that branch for steps
3 and 4.

### 1. Merge the final PR

```bash
gh pr merge <PR number> --repo rayhankhilji/sotto --merge
```

```bash
git switch main
```

```bash
git pull --ff-only origin main
```

### 2. Choose signed or unsigned

**Signed and notarized** (needs a paid Apple Developer account and a Developer ID Application certificate).
Add the six Apple secrets from the table above, each from a file or prompt, never pasted into a shared shell
history:

```bash
base64 -i DeveloperID.p12 | gh secret set APPLE_CERTIFICATE_P12 --repo rayhankhilji/sotto
```

```bash
gh secret set APPLE_CERTIFICATE_PASSWORD --repo rayhankhilji/sotto
```

```bash
gh secret set APPLE_SIGNING_IDENTITY --repo rayhankhilji/sotto
```

```bash
gh secret set APPLE_ID --repo rayhankhilji/sotto
```

```bash
gh secret set APPLE_TEAM_ID --repo rayhankhilji/sotto
```

```bash
gh secret set APPLE_APP_SPECIFIC_PASSWORD --repo rayhankhilji/sotto
```

**Unsigned** (ad hoc signed, no Apple account): add none of them. The run says "No Developer ID secrets" in a
notice and macOS will block the first open; `docs/INSTALL.md`, linked from the release notes, walks users
through Open Anyway and re-granting Accessibility after updates.

Either way, to mirror the DMGs to `rayhankhilji/sotto-app` automatically, add the token first:

```bash
gh secret set SOTTO_APP_RELEASE_TOKEN --repo rayhankhilji/sotto
```

### 3. Rehearse (dry run, publishes nothing)

```bash
gh workflow run release.yml --repo rayhankhilji/sotto --ref main -f dry_run=true -f version=0.1.0
```

```bash
gh run list --repo rayhankhilji/sotto --workflow release.yml --limit 1
```

```bash
gh run watch <run id> --repo rayhankhilji/sotto --exit-status
```

```bash
gh run download <run id> --repo rayhankhilji/sotto --name release-assets --dir /tmp/sotto-dryrun
```

On a Mac, open `/tmp/sotto-dryrun/Sotto-AppleSilicon.dmg` (or the Intel one), install it as `docs/INSTALL.md`
says and make sure it starts. On the signed path, the notarize step must have said "accepted and stapled".

### 4. Tag

```bash
git tag -a v0.1.0 -m "Sotto 0.1.0"
```

```bash
git push origin v0.1.0
```

### 5. Watch

```bash
gh run list --repo rayhankhilji/sotto --workflow release.yml --event push --limit 1
```

```bash
gh run watch <run id> --repo rayhankhilji/sotto --exit-status
```

If a job fails for a flaky reason, re-run only the failed jobs; nothing was published unless the publish job
ran. The common one: macOS arm64 runners are sometimes short, and a job queued for 15 minutes is cancelled with
"The job was not acquired by Runner of type hosted". Network timeouts and slow notarization are the others:

```bash
gh run rerun <run id> --repo rayhankhilji/sotto --failed
```

If it needs a code fix and no release was created, fix it through a PR, then delete the tag and tag again:

```bash
git push origin :refs/tags/v0.1.0
```

### 6. Verify the release

```bash
gh release view v0.1.0 --repo rayhankhilji/sotto
```

It should list `Sotto-AppleSilicon.dmg`, `Sotto-Intel.dmg`, `sotto-darwin-arm64`, `sotto-darwin-x64` and
`SHA256SUMS`, with the notes from `scripts/release-notes.md`. Don't mark it a pre-release: the site's
`/releases/latest/download/…` links skip pre-releases.

```bash
gh release download v0.1.0 --repo rayhankhilji/sotto --dir /tmp/sotto-v0.1.0
```

```bash
cd /tmp/sotto-v0.1.0 && shasum -a 256 -c SHA256SUMS
```

On a Mac, mount the DMG for that Mac and check the app's signature:

```bash
hdiutil attach /tmp/sotto-v0.1.0/Sotto-AppleSilicon.dmg
```

```bash
spctl --assess --type execute --verbose=2 /Volumes/Sotto/Sotto.app
```

Signed path: `accepted` and `source=Notarized Developer ID`. Unsigned path: `rejected` is expected; then
install it by the Open Anyway steps in `docs/INSTALL.md` to see what users see.

```bash
hdiutil detach /Volumes/Sotto
```

### 7. Mirror to sotto-app (optional)

With `SOTTO_APP_RELEASE_TOKEN` set before the tag, the publish job already did it:

```bash
gh release view v0.1.0 --repo rayhankhilji/sotto-app
```

Without it, mirror by hand (needs `gh` logged in as an account that can write to `rayhankhilji/sotto-app`):

```bash
gh release view v0.1.0 --repo rayhankhilji/sotto --json body --jq .body > /tmp/sotto-v0.1.0/NOTES.md
```

```bash
gh release create v0.1.0 --repo rayhankhilji/sotto-app --title "Sotto 0.1.0" --notes-file /tmp/sotto-v0.1.0/NOTES.md /tmp/sotto-v0.1.0/Sotto-AppleSilicon.dmg /tmp/sotto-v0.1.0/Sotto-Intel.dmg /tmp/sotto-v0.1.0/SHA256SUMS
```

Then check that the site's link resolves (the last status line should be `200`):

```bash
curl -sIL https://github.com/rayhankhilji/sotto-app/releases/latest/download/Sotto-AppleSilicon.dmg | grep HTTP
```
