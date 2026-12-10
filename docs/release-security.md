# Release security and fuzz testing

This branch is based on the source of v5.9.19-r2. Do not replace the default branch or publish a release until the divergent histories have been reconciled.

- Parser mutation tests use synthetic inputs, a fixed seed and both host awk and BusyBox awk when available.
- Go's coverage-guided fuzzing exercises the offline Amnezia configuration decoder and profile extraction. It does not contact a VPN provider.
- Existing native APK signing uses the configured release secret and checks the public key against the repository key. Non-release builds use temporary keys. The final normalized APKs are verified before upload; manifests are generated from the same package bytes.
- Future release artifacts receive signed build provenance, verified before publication. This does not replace native APK signatures or authenticate an IPK feed.
- No security result or badge is claimed until the corresponding test or verification has succeeded.
