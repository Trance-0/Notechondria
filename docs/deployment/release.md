# Publish a verified stable release

A commit on `main` is a candidate. Keep the remote branch set unchanged.
Run the suites on Jenkins and publish only an explicitly approved stable tag
named `v<major>.<minor>.<patch>`. The tag, `VERSION` and CLI package must agree.

## 1. Verify the commit before it reaches a public builder

1. Commit the intended changes locally. Check the full SHA, diff, version,
   release note and its `SUMMARY.md` entry. Start from the current upstream
   main so the final update is a fast-forward.
2. Stage a committed snapshot using
   `python deployment/jenkins/snapshot_source.py . ../candidate`. Copy only
   `source.tar.gz` and `SHA256SUMS` to the private Jenkins
   `notechondria-verify` input directory. The job validates the archive and
   extracts its embedded Git SHA.
3. Start `notechondria-verify` on spark-e004. Inspect the [required checks](deploy.md).
   If any fail, correct the cause and rerun the new commit. Inspect the
   screenshots for layout, language, keyboard and reading issues.
4. Download the successful build's `revision` and `artifacts/`. Confirm
   `revision` equals the commit being promoted and verify `SHA256SUMS`. Keep the
   original artifact bytes. `backend.sha256` is the fingerprint of the image
   inputs. The Pages archive contains `release.json` with the tested commit,
   version and Jenkins build number.

## 2. Prepare distribution files

- After approval, push only the version tag on that exact SHA. Do not move
  an existing release tag. Record a success status on that SHA in
  `jenkins/notechondria` only after confirming the Jenkins evidence. The
  status description consists of the lowercase backend SHA-256, a space
  and the lowercase Pages archive SHA-256, in that order. The two deployment
  paths compare these independently with the artifacts they receive.
- Dispatch the **Native packages** workflow (`portal-release.yml`) on the
  verified tag. It requires that Jenkins status and has read-only permissions.
  Each platform runner packages Editor, Library and Portal in sequence.
  These are packaging jobs. Jenkins owns the test runs.
- Collect the five sets of workflow artifacts for the identical SHA. Include
  the template ZIP, Pages archive, MCP wheel and source distribution from
  Jenkins. Prepare a checksum list covering the final downloads. Keep
  screenshots, logs, test data, credentials and the source snapshot private.
- Create a GitHub release draft on the existing tag. Check every filename,
  digest and platform label before publishing it as a stable release.
  Pre-releases and drafts do not publish Pages.

| Native download | Distribution |
| --- | --- |
| Linux x64 | Extract the tarball and keep its library and data directories together |
| Windows x64 | Extract the entire ZIP before launching the executable |
| macOS | App bundle for the macOS runner architecture, without Apple notarization |
| Android | Release-mode APK with a development key, for sideloading |
| iOS | Unsigned app bundle, requires signing for device installation |

For Android, export local data before changing signing keys. A development
key from a disposable runner may require a fresh installation for a future
build. On Windows, extract each app to its own directory. Existing Windows
installations retain their application support location and app-specific
preference prefixes.

Store signing and PyPI publication are separate operations. The wheel can
be installed directly from the [stable downloads](https://github.com/Trance-0/Notechondria/releases/latest).

## 3. Promote and verify

1. Configure GitHub Pages to use **GitHub Actions**. The `github-pages`
   environment must allow the approved version tag. **Stable Pages** uses
   the published asset, compares its digest with Jenkins and checks the
   embedded SHA and version. If a new workflow was registered after the
   release event, dispatch `pages.yml` on the same published tag.
2. Fast-forward the existing `main` to the verified commit. Check the
   Docker Jenkins webhook job's cause, SHA and result. This push may also
   reach Northflank. Its default backend image stage checks the release and
   source fingerprint. An unverified checkout cannot promote a new image.
3. Run the manual Jenkins `notechondria-release` job with `RELEASE_TAG` and
   `RELEASE_COMMIT`. It verifies the tag again, backs up the running database
   and promotes the stack. See the [operator guide](deploy.md).
4. Verify the [public API](https://notechondria.trance-0.com/api/v1/handshake/),
   [Pages metadata](https://trance-0.github.io/Notechondria/release.json),
   all three compiled app versions and the [documentation](https://trance-0.github.io/Notechondria/docs/).
   Run the Jenkins browser checks against the live URLs.

For a failed release, keep the previous deployment where possible. Use the
approved prior tag for recovery after checking schema compatibility. Make
fixes in a new version. Never retarget a published tag or reset a database
to hide a failed migration.
