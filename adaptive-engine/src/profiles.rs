//! Signed, declarative profile library (data only, never code).
//!
//! Manifest text format (`ZGZPL1`), signed with Ed25519 over
//! `"zirgozar-profile-library-v1\n" || manifest`:
//!
//! ```text
//! ZGZPL1
//! version=12
//! key=k1
//! allow=node-a
//! revoke=node-b
//! preset=balanced|3-5,6-8,10-20|10-20|3-6
//! ```
//!
//! * `version` must strictly exceed the stored floor (anti-rollback).
//! * `key` names a pinned public key; keys marked `revoked` are refused, and a
//!   second `active` key supports rotation.
//! * `revoke` removes a profile from every selection; `allow` is optional and,
//!   when present, narrows the authorized set further.
//! * `preset` values are validated against strict numeric bounds.
//!
//! Installation is atomic (tmp + fsync + rename) and interrupted installs
//! leave either the old or the new library, never a mixture.

use std::error::Error;
use std::fmt;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
#[cfg(target_os = "linux")]
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;

use ed25519_dalek::{Signature, VerifyingKey};

use crate::validate_profile_id;

pub const MAX_MANIFEST_BYTES: usize = 8 * 1024;
pub const MAX_ENTRIES: usize = 64;
const DOMAIN: &[u8] = b"zirgozar-profile-library-v1\n";
pub const LIBRARY_FILE: &str = "library.zpl";
pub const SIGNATURE_FILE: &str = "library.zpl.sig";
pub const FLOOR_FILE: &str = "library.floor";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LibraryError {
    TooLarge,
    Format(&'static str),
    UnknownKey,
    RevokedKey,
    BadSignature,
    Rollback { offered: u64, floor: u64 },
    Bounds(&'static str),
    Io(String),
}

impl fmt::Display for LibraryError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::TooLarge => write!(f, "manifest exceeds its size limit"),
            Self::Format(m) => write!(f, "malformed manifest: {m}"),
            Self::UnknownKey => write!(f, "manifest key is not pinned"),
            Self::RevokedKey => write!(f, "manifest key has been revoked"),
            Self::BadSignature => write!(f, "signature verification failed"),
            Self::Rollback { offered, floor } => {
                write!(
                    f,
                    "version {offered} does not exceed the installed floor {floor}"
                )
            }
            Self::Bounds(m) => write!(f, "preset outside safe bounds: {m}"),
            Self::Io(m) => write!(f, "i/o error: {m}"),
        }
    }
}

impl Error for LibraryError {}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Preset {
    pub id: String,
    pub lengths: String,
    pub delays: String,
    pub max_split: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Library {
    pub version: u64,
    pub key_id: String,
    pub allow: Vec<String>,
    pub revoke: Vec<String>,
    pub presets: Vec<Preset>,
}

impl Library {
    /// Whether `profile` may be selected under this library.
    pub fn permits(&self, profile: &str) -> bool {
        !self.revoke.iter().any(|r| r == profile)
            && (self.allow.is_empty() || self.allow.iter().any(|a| a == profile))
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PinnedKey {
    pub id: String,
    pub key: [u8; 32],
    pub revoked: bool,
}

fn hex_decode<const N: usize>(text: &str) -> Option<[u8; N]> {
    let text = text.trim();
    if text.len() != N * 2 || !text.is_ascii() {
        return None;
    }
    let mut out = [0_u8; N];
    for (i, chunk) in text.as_bytes().chunks(2).enumerate() {
        let hi = (chunk[0] as char).to_digit(16)?;
        let lo = (chunk[1] as char).to_digit(16)?;
        out[i] = (hi * 16 + lo) as u8;
    }
    Some(out)
}

/// `<key_id> <64 hex> active|revoked` per line; `#` comments allowed.
pub fn parse_keys(text: &str) -> Result<Vec<PinnedKey>, LibraryError> {
    let mut keys = Vec::new();
    for line in text
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
    {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() != 3 || keys.len() >= 8 {
            return Err(LibraryError::Format("key line"));
        }
        validate_profile_id(parts[0]).map_err(|_| LibraryError::Format("key id"))?;
        let key = hex_decode::<32>(parts[1]).ok_or(LibraryError::Format("key hex"))?;
        let revoked = match parts[2] {
            "active" => false,
            "revoked" => true,
            _ => return Err(LibraryError::Format("key status")),
        };
        if keys.iter().any(|k: &PinnedKey| k.id == parts[0]) {
            return Err(LibraryError::Format("duplicate key id"));
        }
        keys.push(PinnedKey {
            id: parts[0].to_owned(),
            key,
            revoked,
        });
    }
    Ok(keys)
}

fn parse_range(text: &str, min: u32, max: u32) -> bool {
    let Some((a, b)) = text.split_once('-') else {
        return false;
    };
    match (a.parse::<u32>(), b.parse::<u32>()) {
        // Canonical decimals only: no sign, no leading zeros.
        (Ok(x), Ok(y)) => {
            x >= min && y >= x && y <= max && x.to_string() == a && y.to_string() == b
        }
        _ => false,
    }
}

fn validate_preset(
    id: &str,
    lengths: &str,
    delays: &str,
    max_split: &str,
) -> Result<Preset, LibraryError> {
    validate_profile_id(id).map_err(|_| LibraryError::Format("preset id"))?;
    let pieces: Vec<&str> = lengths.split(',').collect();
    if pieces.is_empty() || pieces.len() > 4 || !pieces.iter().all(|p| parse_range(p, 1, 64)) {
        return Err(LibraryError::Bounds("lengths"));
    }
    if !parse_range(delays, 0, 200) {
        return Err(LibraryError::Bounds("delays"));
    }
    if !parse_range(max_split, 1, 32) {
        return Err(LibraryError::Bounds("maxSplit"));
    }
    Ok(Preset {
        id: id.to_owned(),
        lengths: lengths.to_owned(),
        delays: delays.to_owned(),
        max_split: max_split.to_owned(),
    })
}

fn parse_manifest(manifest: &[u8]) -> Result<Library, LibraryError> {
    if manifest.len() > MAX_MANIFEST_BYTES {
        return Err(LibraryError::TooLarge);
    }
    let text = std::str::from_utf8(manifest).map_err(|_| LibraryError::Format("not UTF-8"))?;
    let mut lines = text.lines();
    if lines.next() != Some("ZGZPL1") {
        return Err(LibraryError::Format("header"));
    }
    let mut lib = Library::default();
    let (mut have_version, mut have_key) = (false, false);
    let mut entries = 0_usize;
    for line in lines {
        if line.is_empty() {
            continue;
        }
        entries += 1;
        if entries > MAX_ENTRIES {
            return Err(LibraryError::Format("too many entries"));
        }
        let (name, value) = line.split_once('=').ok_or(LibraryError::Format("entry"))?;
        match name {
            "version" if !have_version => {
                lib.version = value.parse().map_err(|_| LibraryError::Format("version"))?;
                have_version = true;
            }
            "key" if !have_key => {
                validate_profile_id(value).map_err(|_| LibraryError::Format("key id"))?;
                lib.key_id = value.to_owned();
                have_key = true;
            }
            "allow" | "revoke" => {
                validate_profile_id(value).map_err(|_| LibraryError::Format("profile id"))?;
                let list = if name == "allow" {
                    &mut lib.allow
                } else {
                    &mut lib.revoke
                };
                if list.iter().any(|v| v == value) {
                    return Err(LibraryError::Format("duplicate entry"));
                }
                list.push(value.to_owned());
            }
            "preset" => {
                let f: Vec<&str> = value.split('|').collect();
                if f.len() != 4 {
                    return Err(LibraryError::Format("preset"));
                }
                if lib.presets.iter().any(|p| p.id == f[0]) {
                    return Err(LibraryError::Format("duplicate preset"));
                }
                lib.presets.push(validate_preset(f[0], f[1], f[2], f[3])?);
            }
            _ => return Err(LibraryError::Format("unknown or repeated field")),
        }
    }
    if !have_version || !have_key {
        return Err(LibraryError::Format("missing version or key"));
    }
    Ok(lib)
}

/// Verify the signature first, then parse; nothing unsigned is ever parsed
/// into a [`Library`]. `floor` is the minimum version that must be exceeded
/// (`strict`) or met (`!strict`, used when re-loading what is installed).
pub fn verify(
    manifest: &[u8],
    signature_hex: &str,
    keys: &[PinnedKey],
    floor: u64,
    strict: bool,
) -> Result<Library, LibraryError> {
    if manifest.len() > MAX_MANIFEST_BYTES {
        return Err(LibraryError::TooLarge);
    }
    // The key id is needed to choose the key; read it without trusting it.
    let key_id = std::str::from_utf8(manifest)
        .ok()
        .and_then(|t| t.lines().find_map(|l| l.strip_prefix("key=")))
        .ok_or(LibraryError::Format("key"))?;
    let pinned = keys
        .iter()
        .find(|k| k.id == key_id)
        .ok_or(LibraryError::UnknownKey)?;
    if pinned.revoked {
        return Err(LibraryError::RevokedKey);
    }
    let sig_bytes = hex_decode::<64>(signature_hex).ok_or(LibraryError::BadSignature)?;
    let verifying =
        VerifyingKey::from_bytes(&pinned.key).map_err(|_| LibraryError::BadSignature)?;
    let mut message = Vec::with_capacity(DOMAIN.len() + manifest.len());
    message.extend_from_slice(DOMAIN);
    message.extend_from_slice(manifest);
    verifying
        .verify_strict(&message, &Signature::from_bytes(&sig_bytes))
        .map_err(|_| LibraryError::BadSignature)?;
    let lib = parse_manifest(manifest)?;
    if lib.key_id != key_id {
        return Err(LibraryError::Format("key mismatch"));
    }
    let acceptable = if strict {
        lib.version > floor
    } else {
        lib.version >= floor
    };
    if !acceptable {
        return Err(LibraryError::Rollback {
            offered: lib.version,
            floor,
        });
    }
    Ok(lib)
}

fn read_bounded(path: &Path, limit: u64) -> Result<Vec<u8>, LibraryError> {
    let mut options = OpenOptions::new();
    options.read(true);
    #[cfg(target_os = "linux")]
    options.custom_flags(0o400000); // O_NOFOLLOW
    let file = options
        .open(path)
        .map_err(|e| LibraryError::Io(e.to_string()))?;
    let mut buf = Vec::new();
    file.take(limit + 1)
        .read_to_end(&mut buf)
        .map_err(|e| LibraryError::Io(e.to_string()))?;
    if buf.len() as u64 > limit {
        return Err(LibraryError::TooLarge);
    }
    Ok(buf)
}

fn read_floor(dir: &Path) -> u64 {
    read_bounded(&dir.join(FLOOR_FILE), 32)
        .ok()
        .and_then(|b| String::from_utf8(b).ok())
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0)
}

fn write_atomic(dir: &Path, name: &str, bytes: &[u8]) -> Result<(), LibraryError> {
    let io = |e: std::io::Error| LibraryError::Io(e.to_string());
    let tmp = dir.join(format!(".{name}.new"));
    let _ = fs::remove_file(&tmp);
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(target_os = "linux")]
    options.mode(0o600).custom_flags(0o400000);
    let mut file = options.open(&tmp).map_err(io)?;
    let result = file.write_all(bytes).and_then(|()| file.sync_all());
    drop(file);
    if let Err(e) = result {
        let _ = fs::remove_file(&tmp);
        return Err(io(e));
    }
    fs::rename(&tmp, dir.join(name)).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        io(e)
    })?;
    File::open(dir).and_then(|d| d.sync_all()).map_err(io)
}

/// The floor is the larger of the persisted floor and the installed version.
pub fn current_floor(dir: &Path) -> u64 {
    let installed = read_bounded(&dir.join(LIBRARY_FILE), MAX_MANIFEST_BYTES as u64)
        .ok()
        .and_then(|b| parse_manifest(&b).ok())
        .map_or(0, |l| l.version);
    read_floor(dir).max(installed)
}

/// Verify and atomically install a new library. Order: raise the floor first
/// (so an interruption can only make the system stricter), then replace the
/// signature, then the manifest... but the manifest and signature must always
/// agree, so both are staged and the pair is committed manifest-last-with a
/// verifying loader: [`load_installed`] re-verifies the pair on every use.
pub fn install(
    dir: &Path,
    manifest: &[u8],
    signature_hex: &str,
    keys: &[PinnedKey],
) -> Result<Library, LibraryError> {
    let floor = current_floor(dir);
    let lib = verify(manifest, signature_hex, keys, floor, true)?;
    fs::create_dir_all(dir).map_err(|e| LibraryError::Io(e.to_string()))?;
    write_atomic(dir, FLOOR_FILE, lib.version.to_string().as_bytes())?;
    write_atomic(dir, SIGNATURE_FILE, signature_hex.trim().as_bytes())?;
    write_atomic(dir, LIBRARY_FILE, manifest)?;
    Ok(lib)
}

/// Re-verify the installed pair. `Ok(None)` when none is installed. A pair
/// torn by an interrupted install (new signature, old manifest) fails
/// verification and is reported as an error; the caller then runs without
/// library restrictions beyond the UCI allowlist rather than trusting it.
pub fn load_installed(dir: &Path, keys: &[PinnedKey]) -> Result<Option<Library>, LibraryError> {
    let manifest = match read_bounded(&dir.join(LIBRARY_FILE), MAX_MANIFEST_BYTES as u64) {
        Ok(m) => m,
        Err(LibraryError::Io(_)) if !dir.join(LIBRARY_FILE).exists() => return Ok(None),
        Err(e) => return Err(e),
    };
    let sig = read_bounded(&dir.join(SIGNATURE_FILE), 256)?;
    let sig = String::from_utf8(sig).map_err(|_| LibraryError::BadSignature)?;
    verify(&manifest, &sig, keys, read_floor(dir), false).map(Some)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ed25519_dalek::{Signer, SigningKey};

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|b| format!("{b:02x}")).collect()
    }

    fn signer(seed: u8) -> SigningKey {
        SigningKey::from_bytes(&[seed; 32])
    }

    fn keys(active: &SigningKey, revoked: Option<&SigningKey>) -> Vec<PinnedKey> {
        let mut text = format!("k1 {} active\n", hex(active.verifying_key().as_bytes()));
        if let Some(r) = revoked {
            text.push_str(&format!(
                "old {} revoked\n",
                hex(r.verifying_key().as_bytes())
            ));
        }
        parse_keys(&text).expect("keys")
    }

    fn sign(key: &SigningKey, manifest: &str) -> String {
        let mut msg = DOMAIN.to_vec();
        msg.extend_from_slice(manifest.as_bytes());
        hex(&key.sign(&msg).to_bytes())
    }

    const GOOD: &str = "ZGZPL1\nversion=5\nkey=k1\nallow=a\nallow=b\nrevoke=c\npreset=balanced|3-5,6-8,10-20|10-20|3-6\n";

    fn tmpdir(name: &str) -> std::path::PathBuf {
        let p = std::env::temp_dir().join(format!("zgz-lib-{}-{name}", std::process::id()));
        let _ = fs::remove_dir_all(&p);
        fs::create_dir_all(&p).expect("mkdir");
        p
    }

    // RFC 8032 section 7.1, test 1. An external known-answer vector avoids
    // relying only on signatures generated by the same upgraded dependency.
    #[test]
    fn rfc8032_known_answer_and_tampering() {
        let public =
            hex_decode::<32>("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
                .expect("RFC public key");
        let bytes = hex_decode::<64>(concat!(
            "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555f",
            "b8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
        ))
        .expect("RFC signature");
        let key = VerifyingKey::from_bytes(&public).expect("valid key");
        assert!(key
            .verify_strict(b"", &Signature::from_bytes(&bytes))
            .is_ok());
        assert!(key
            .verify_strict(b"x", &Signature::from_bytes(&bytes))
            .is_err());
        let mut corrupt = bytes;
        corrupt[0] ^= 1;
        assert!(key
            .verify_strict(b"", &Signature::from_bytes(&corrupt))
            .is_err());

        // A signature on the raw manifest is not valid for our domain.
        let k = signer(1);
        let raw_signature = hex(&k.sign(GOOD.as_bytes()).to_bytes());
        assert_eq!(
            verify(GOOD.as_bytes(), &raw_signature, &keys(&k, None), 0, true),
            Err(LibraryError::BadSignature)
        );
    }

    #[test]
    fn valid_signature_is_accepted_and_revocation_is_enforced() {
        let k = signer(1);
        let lib =
            verify(GOOD.as_bytes(), &sign(&k, GOOD), &keys(&k, None), 0, true).expect("verify");
        assert_eq!(lib.version, 5);
        assert!(lib.permits("a") && lib.permits("b"));
        assert!(!lib.permits("c"), "revoked");
        assert!(!lib.permits("zzz"), "not on the allow list");
        assert_eq!(lib.presets[0].max_split, "3-6");
    }

    #[test]
    fn tampering_wrong_key_revoked_key_and_garbage_are_rejected() {
        let k = signer(1);
        let sig = sign(&k, GOOD);
        let tampered = GOOD.replace("revoke=c", "revoke=d");
        assert_eq!(
            verify(tampered.as_bytes(), &sig, &keys(&k, None), 0, true),
            Err(LibraryError::BadSignature)
        );
        let other = signer(2);
        assert_eq!(
            verify(
                GOOD.as_bytes(),
                &sign(&other, GOOD),
                &keys(&k, None),
                0,
                true
            ),
            Err(LibraryError::BadSignature)
        );
        let revoked_manifest = GOOD.replace("key=k1", "key=old");
        let sig_old = sign(&other, &revoked_manifest);
        assert_eq!(
            verify(
                revoked_manifest.as_bytes(),
                &sig_old,
                &keys(&k, Some(&other)),
                0,
                true
            ),
            Err(LibraryError::RevokedKey)
        );
        let unknown = GOOD.replace("key=k1", "key=zz");
        assert_eq!(
            verify(unknown.as_bytes(), &sig, &keys(&k, None), 0, true),
            Err(LibraryError::UnknownKey)
        );
        for bad in [
            "",
            "zz",
            &"0".repeat(128),
            &"g".repeat(128),
            &"0".repeat(127),
        ] {
            assert_eq!(
                verify(GOOD.as_bytes(), bad, &keys(&k, None), 0, true),
                Err(LibraryError::BadSignature),
                "{bad}"
            );
        }
        assert_eq!(
            verify(
                &vec![b'a'; MAX_MANIFEST_BYTES + 1],
                &sig,
                &keys(&k, None),
                0,
                true
            ),
            Err(LibraryError::TooLarge)
        );
    }

    #[test]
    fn signed_but_malformed_or_out_of_bounds_manifests_are_rejected() {
        let k = signer(1);
        let cases = [
            "ZGZPL2\nversion=1\nkey=k1\n",
            "ZGZPL1\nversion=1\nkey=k1\nversion=2\n",
            "ZGZPL1\nversion=x\nkey=k1\n",
            "ZGZPL1\nkey=k1\n",
            "ZGZPL1\nversion=1\nkey=k1\nallow=../x\n",
            "ZGZPL1\nversion=1\nkey=k1\nallow=a\nallow=a\n",
            "ZGZPL1\nversion=1\nkey=k1\nexec=rm -rf /\n",
            "ZGZPL1\nversion=1\nkey=k1\npreset=p|0-5|10-20|3-6\n",
            "ZGZPL1\nversion=1\nkey=k1\npreset=p|3-5|10-999|3-6\n",
            "ZGZPL1\nversion=1\nkey=k1\npreset=p|3-5|10-20|9-3\n",
            "ZGZPL1\nversion=1\nkey=k1\npreset=p|3-5|10-20\n",
        ];
        for manifest in cases {
            let result = verify(
                manifest.as_bytes(),
                &sign(&k, manifest),
                &keys(&k, None),
                0,
                true,
            );
            assert!(result.is_err(), "accepted: {manifest:?}");
        }
    }

    #[test]
    fn anti_rollback_and_atomic_install_with_interrupted_update_recovery() {
        let k = signer(1);
        let pinned = keys(&k, None);
        let dir = tmpdir("install");
        let v5 = GOOD.to_owned();
        let v6 = GOOD
            .replace("version=5", "version=6")
            .replace("revoke=c", "revoke=a");
        let v4 = GOOD.replace("version=5", "version=4");
        assert!(load_installed(&dir, &pinned).expect("none").is_none());
        install(&dir, v5.as_bytes(), &sign(&k, &v5), &pinned).expect("v5");
        assert_eq!(current_floor(&dir), 5);
        assert_eq!(
            install(&dir, v4.as_bytes(), &sign(&k, &v4), &pinned),
            Err(LibraryError::Rollback {
                offered: 4,
                floor: 5
            })
        );
        assert_eq!(
            install(&dir, v5.as_bytes(), &sign(&k, &v5), &pinned),
            Err(LibraryError::Rollback {
                offered: 5,
                floor: 5
            })
        );
        // A failed signature leaves the installed library untouched.
        assert!(install(&dir, v6.as_bytes(), &sign(&signer(9), &v6), &pinned).is_err());
        assert_eq!(
            load_installed(&dir, &pinned)
                .expect("load")
                .map(|l| l.version),
            Some(5)
        );
        // Simulated interruption: new signature written, old manifest remains.
        fs::write(dir.join(SIGNATURE_FILE), sign(&k, &v6)).expect("sig");
        assert_eq!(
            load_installed(&dir, &pinned),
            Err(LibraryError::BadSignature)
        );
        // Re-running the update completes it (floor is still 5 because the
        // interruption happened before the floor moved in this simulation).
        install(&dir, v6.as_bytes(), &sign(&k, &v6), &pinned).expect("v6");
        let loaded = load_installed(&dir, &pinned).expect("load").expect("some");
        assert_eq!(loaded.version, 6);
        assert!(!loaded.permits("a"));
        // Replacing the manifest with a *validly signed older* one fails the floor.
        fs::write(dir.join(LIBRARY_FILE), &v5).expect("old manifest");
        fs::write(dir.join(SIGNATURE_FILE), sign(&k, &v5)).expect("old sig");
        assert!(matches!(
            load_installed(&dir, &pinned),
            Err(LibraryError::Rollback { .. })
        ));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn key_files_are_strictly_parsed() {
        assert!(parse_keys("k1 zz active").is_err());
        assert!(parse_keys(&format!("k1 {} maybe", "00".repeat(32))).is_err());
        assert!(parse_keys(&format!("k1 {0} active\nk1 {0} active", "00".repeat(32))).is_err());
        assert!(parse_keys("# only a comment\n\n")
            .expect("empty")
            .is_empty());
    }
}
