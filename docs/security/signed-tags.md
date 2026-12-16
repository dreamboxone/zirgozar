# Signed release tags

New public release tags must be annotated OpenPGP signed tags. Existing tags and
releases remain immutable. A tag authenticates a source commit; it does not
authenticate independently downloaded package bytes. Keep native APK signature,
signed feed and GitHub artifact attestation verification in place, as described
in [release verification](verification.md).

## Establish authority before the next release

The owner chooses consenting release custodians and generates their signing
keys on a separate offline or hardware-backed signing system. Private keys
should use Ed25519 or RSA with at least 3072 bits, an appropriate expiry and
SHA-256 or a stronger SHA-2 digest. The public policy review must confirm these
properties and a usable revocation certificate. Private keys
must never be stored on GitHub, CI runners, public distribution servers, in
repository files, logs or pull requests. Maintain encrypted offline recovery
and a tested revocation plan with a genuine continuity custodian.

Export **only the public key** as an armored `.asc` file under
`docs/security/release-signers/`, and add its full 40-hex primary fingerprint to
`fingerprints.txt`. Publish that fingerprint through a separately authenticated
owner channel. Two independent reviewers must verify the fingerprint with the
owner and review key capabilities, expiry and custody before merging the trust
policy into master. Key rotation and revocation require the same review. Remove
revoked/compromised authority promptly; retain historical public verification
material with an explanation and dates. Never obtain a trust root only from
the untrusted tag being verified.

No signer is currently configured. Tag builds deliberately fail closed until
the owner completes this ceremony. Do not populate the file with a fixture key.

## Sign on the separate signing system

Use the actual version already recorded by the project; do not change versions
as part of signing. Review the exact master commit, CI and two human approvals.
Fetch master, and confirm the commit is already on it. Substitute the approved
fingerprint, release tag and full commit SHA below:

```sh
git fetch origin master --tags
git -c gpg.format=openpgp tag -s -u FULL_PRIMARY_FINGERPRINT \
    -m 'Release TAG' TAG FULL_COMMIT_SHA
python3 .github/scripts/verify-release-tag.py TAG FULL_COMMIT_SHA \
    /path/to/independently-reviewed/release-signers
git push origin refs/tags/TAG
```

Replace `TAG` with a name beginning with `v` and a digit. Do not move an existing
tag or use `--force`. The release scope job verifies the signature before package
builds, using the verifier and public trust policy from master, an isolated
temporary keyring, and the expected event commit. It also checks master ancestry.
Protect `v*` tags with repository rules restricting creation to release custodians
and prohibiting updates/deletions and bypasses. Review release-workflow changes
with the same care as public-key changes: a workflow is part of the trust boundary.

## Verify as a user

Clone the official repository over HTTPS, fetch the tag and master, and obtain
the reviewed public-key policy and verifier through a trusted channel. Compare
the full fingerprint with the independent owner announcement before importing
or accepting any key. Run the verifier above with the expected full source
commit, not an arbitrary value supplied by an untrusted download. Verification
must fail on missing, expired, revoked or unknown keys and on modified tags.
The script never retrieves keys from a keyserver. After source verification,
verify the package's native signature/feed and artifact attestation separately.

The offline fixture suite (`python3 test/test-contribution-policy.py`) proves
the verifier accepts a synthetic signed tag and rejects unsigned, lightweight,
wrong-signer and wrong-commit tags. A production signed tag, owner fingerprint
announcement and successful release run are still required evidence for
`version_tags_signed`; this process document alone does not satisfy it.
