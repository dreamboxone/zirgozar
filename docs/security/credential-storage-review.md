# Credential storage review

The Silver credential agility requirement concerns separate credential/key files and replacement without recompilation, not simply restrictive file permissions. This is an implementation review plan, not a claim of compliance.

## Confirmed storage paths requiring review

- The Amnezia Go helper stores account JSON in /etc/zirgozar/amnezia by default. Its account includes the private key, provider configuration, profile, expiry and installation identity. saveAccount uses a temporary file with mode 0600 and rename; the file still mixes secrets and metadata.
- The main package stages /etc/config/zirgozar, /etc/config/zirgozar_clients and /etc/config/zirgozar_server. The server config is initially installed with restricted permissions in the shared staging function. The APK/IPK finalizers previously reset its mode to 0644; preserve the intended 0600 after mode normalization and test fresh APK installation and the IPK archive. Deployed existing configurations and other credentials still require review.
- The existing [cryptography documentation](cryptography.md) identifies outbound credentials, server keys, HAProxy password verifiers and backups as sensitive. The [package builder](../../build/packages.inc.sh) preserves configurations across upgrades; any migration must preserve its recovery behavior.

## Proposed acceptance conditions

### JSON credential templates (development)

`zgz-credential-profile ROOT REFERENCE` renders a local JSON template. The
root's `profiles` and `secrets` directories and its
`secrets/profile-REFERENCE` child must be root-owned 0700 directories.
`profiles/REFERENCE.json` and
`secrets/profile-REFERENCE/credentials.json` must be root-owned, singly
linked regular files of mode 0600. The reference is 1–64 ASCII letters,
digits, underscores or hyphens. The administrator controls ROOT and its parent.

The profile document has `version: 1` and a JSON object in `profile`.
An object containing only `"$credential": "password"` replaces that whole
value with the string under `password` in the separate credentials document.
Nested objects and arrays are supported. Missing or unused credentials,
unknown placeholder properties, invalid versions, oversized data, symbolic
links and excessive nesting are rejected. Rendering produces private runtime
configuration on stdout; keep it within the private configuration pipeline.

For a local UCI node, `link=profile+file://REFERENCE` selects the rendered
profile. The template must produce exactly one parsed node. Stored-record and
full-profile overrides are rejected for this mode. Automatic candidate builds
retain the local source binding. Selection writes a private source marker
before saving resolved credentials, and cached startup re-renders the current
template and compares its payload with the saved outbound or bridge document.
Changed or missing credentials require fresh selection. Selecting an ordinary
node clears the marker; reset and restore clear it with the selected cache.
Downloaded subscription links cannot invoke this local renderer.

Configuration backups include the private JSON template files in `profiles`,
but exclude the separate `secrets` directory. Restore validates archive paths
and refuses a linked template destination; it writes the templates with 0600
permissions under a private 0700 directory. Recover the separate credentials
from an independent private backup before starting a restored reference node.
The backup/restore fixture passed with GNU and BusyBox tar in WSL, including
the linked-destination rejection case.

This development path has unit and integration tests in WSL for Trojan and a
native Hysteria2 bridge. The Trojan chain-outbound builder reads replaced
credentials and refuses a missing credential file. With `RIG_XRAY` set, the
integration test also runs the generated configuration through the real
Xray `run -test` after rotation and checks that only the current synthetic
credential is present. This passed in WSL (23 checks); it validates engine
configuration acceptance, not a live authenticated connection. The expanded
suite passes 25 checks, including refusal to emit configuration JSON when
the credential file is missing or the selected cache is stale.
Other protocols, full
service start/reload, complete chain topology,
balancing, UI editing/export, backup/restore and migration of existing profiles
still need validation before claiming complete outgoing credential agility.

### OpenVPN credential templates (development)

A local `profile+file://office` node also accepts a template with
`"version":1`, `"format":"openvpn"` and a `profile` object. `profile.config`
contains the public OpenVPN configuration, including public CA/client
certificates. Optional `username`, `password`, `keypass`, `private_key`,
`tls_auth_key`, `tls_crypt_key`, `tls_crypt_v2_key` and `static_key` fields
can use the same `{"$credential":"name"}` placeholders. Keep the matching
values only in `secrets/profile-office/credentials.json`. Username and
password must be provided together; keypass requires a private key.

Secret directives, inline secret blocks and internal credential comments
are rejected in the public configuration. Quoted or escaped directive names
are not supported in this mode. Credential lines cannot contain CR, LF,
NUL or surrounding whitespace; key blocks cannot contain angle brackets.
These restrictions prevent credential values from becoming configuration
directives. Inline UCI OpenVPN credentials cannot override a local template.
The normal OpenVPN parser, profile filtering and security policy still apply.

WSL verification passed eight renderer unit tests and 35 integration checks,
including runtime authentication/passphrase files, private-key replacement
and stale-cache rejection. `test/test-openvpn-live.sh` also established a
real local TLS tunnel and HTTP request first with a separate private key,
then with a replacement key and matching client certificate. The test
verified cleanup of temporary tunnels, routes and locks. This verifies the
private-key path; a live password-authentication server, UI migration and
recovery of existing inline OpenVPN accounts remain to be tested.

### Remaining credential sources and consumers

The local template renderer also accepts `format: "aether"`. Its `profile`
contains the public `aetherCommand` and matching public `outbounds` plumbing;
optional `inbounds`, `routing` and `remarks` are preserved. Put separate
`access_id`, `access_secret` and `access_token` placeholders beside those
public fields. Inline access flags in the command are rejected. Resolved
values are quoted for the existing non-shell command tokenizer, which still
applies its normal allowlist. Control characters and shell metacharacters
not supported by that tokenizer are rejected.

WSL verification passed ten renderer unit tests and 41 integration checks.
The Aether checks exercise import, selected-cache invalidation after token
replacement, changed session identity and delivery of the replacement token
through the production helper to a fixture engine. They do not prove live
provider authentication. The engine currently receives the resolved token
as a process argument; local process visibility and engine-created account
state still need review before claiming complete Aether credential agility.

| Source | Consumer and current separation | Work required for complete support |
| --- | --- | --- |
| Hand-added node links and native JSON profiles in UCI | `section_links` and `zgz-parse` render records consumed by `zgz-mkconfig`, `zgz-sbconfig` and `zgz-bridge`. Most protocols still carry inline passwords, UUID credentials or keys. | Provide a local administrator-controlled template and separate secret values, resolve before parsing, and revalidate all cached and chained selections after replacement. Downloaded subscription contents must not be able to select local files. |
| OpenVPN user/password, private key and key passphrase | The development OpenVPN template resolves persistent credentials from the separate secret document; selected caches are bound and revalidated. Legacy inline settings remain supported. | Validate live password authentication, import/export, UI migration, backup recovery and full startup/reload. |
| Amnezia API subscription, account and rendered profile | The development API-key reference separates `auth_data.api_key`; `account.PrivateKey`, `account.Profile`, provider documents and original exports can still contain keys. | Separate remaining account identity and profile secrets with an atomic migration, preserve renewal and CAPTCHA identity, and verify recovery without relying on inline source copies. |
| Aether access credentials | The development Aether template resolves access credentials from the separate secret document. Rotation invalidates selected caches and changes the rendered session identity. | Verify live provider authentication, engine account state, full service restart/reload, UI migration and process-argument exposure. |
| Separate WireGuard and IKEv2 modes | Existing reference modes validate local files; the WireGuard client mode is limited to fixed standalone selection. | Cover automatic selection, balancing and chains or provide equivalent separate-file operation across those paths; retain identity binding and avoid subscription-driven secret resolution. |
| Backups, generated configurations and cached records | Private runtime files may necessarily contain selected credentials; configuration backups omit separate secret files but may retain legacy inline values. | Inventory every copy and export; document secret recovery and verify rotation, rollback, restore and interrupted operations without losing an existing account. |

This inventory identifies consumers inspected in the source; it is not an
exhaustive secret-field schema. Inbound credentials, proxy URLs, subscription
URLs, WARP and other provider account files need their own field-level entries
before claiming complete credential agility.

Inventory secret-bearing UCI fields, subscription URLs, node JSON, native VPN profiles, Amnezia accounts, runtime files, generated engine configuration, logs and backup archives. Distinguish public identifiers and password verifiers from actual secret values.

Introduce separately stored credentials with restricted ownership and permissions, validated references, atomic replacement and deterministic recovery. Review authorized RPC access and ensure unauthenticated callers cannot resolve the references. Generated third-party configuration may require secret material at execution time; constrain its lifetime and access and document upstream limitations.

Test upgrade from existing releases, missing or malformed credential files, credential rotation without recompilation, backup and restore, rollback, concurrent service operations and accidental disclosure. Avoid printing secrets in CI; use synthetic fixtures. No automatic deletion of legacy credentials until migration has been verified and a recovery path exists.

## Amnezia premium API key reference (development)

An Amnezia premium or external-premium document may set `auth_data.api_key_ref`
to an identifier of 1–64 ASCII letters, digits, underscores or hyphens,
instead of `auth_data.api_key`. Supplying both is rejected. For reference
`office`, the local administrator provisions a root-owned 0700 directory
`/etc/zirgozar/secrets/amnezia-office` under the root-owned 0700
`/etc/zirgozar/secrets` directory, and a root-owned, singly linked regular
0600 file `api-key` inside it. The file contains just the API key on one line;
do not place the key on a command line. The key is read when provisioning or
refreshing and is not written into the account document's `auth_data` field.
Atomically replacing that file rotates the key for the next refresh without a
rebuild. Back up the credential separately and restore it before a refresh.
The saved reference must match the one in the original subscription even
when a cached profile is still valid. Provider responses cannot replace that
reference or persist an echoed API key in `auth_data`; a mismatch fails closed.

This mode does not automatically rewrite existing subscription links or
remove their inline keys. The Amnezia profile and other provider fields may
still contain private keys or other credentials; this change does not meet
the project-wide credential-separation criterion. Existing inline accounts
remain compatible. Tests use synthetic keys and check permissions, references,
rotation and the API authentication field; provider-specific fields and live
router upgrade/restore still need review.

For a premium `vpn://` export that includes a complete client profile, the
development helper can create a reference-based link after the matching API
key has been placed in the private file:

```sh
umask 077
/usr/libexec/zirgozar/zgz-amnezia reference-api-key office < /private/original-link > /private/referenced-link
```

Use the installed helper's actual path if it differs. The command refuses
missing profiles, mismatched key files, mixed credentials, and copies of the
API key elsewhere in the decoded document. Check its exit status before using
the output. **Both link files still contain the embedded VPN profile and may
contain other secrets**; keep them private and do not paste them into logs or
public issues. The converted link has a different account-cache identifier.
It carries the original complete profile but does not migrate or delete the
old cache or UCI entry. Keep a separate encrypted recovery backup, confirm the
new link works and review old copies before removing any original data. API-only
links without a complete profile cannot yet use this converter.

## Optional separate WireGuard server key

The server supports an explicit local administrator-managed key file at `/etc/zirgozar/secrets/server-wireguard.key` when `zirgozar_server.global.key_source=file`. The directory must be owned by the service user with mode 0700 and the single-link regular file by the same user with mode 0600. The value is a canonical, nonzero 32-byte WireGuard key encoded in Base64, optionally followed by a newline. A missing, unsafe or malformed selected file prevents startup, without falling back to an inline value. The LuCI server page does not load the file or offer key generation in this mode. The server public key must match the private key.

To switch an existing server, first make an encrypted recovery backup of its current key and settings. Using the local root shell and a private editor, create the secrets directory and write the existing key into the file with the permissions above; do not enter the key as a shell argument. Set the source with `uci set zirgozar_server.global.key_source=file` and commit. Check the server configuration with `/usr/libexec/zgz-server config >/dev/null` while the server is enabled. Restart and confirm a peer can connect before deleting the legacy inline option with `uci -q delete zirgozar_server.global.private_key; uci commit zirgozar_server`. If validation fails, restore the original settings before restarting. No automatic migration or rotation is performed.

For rotation, stage a new matching key pair, replace the private file atomically with mode 0600, update the public key in UCI, distribute the new public key to the peers and restart the server. Coordinate the cutover through a separate management connection. No code rebuild is needed.

## Optional separate IKEv2 EAP password

A root administrator may provision a local reference for an EAP account, with an explicit server certificate identity. The reference is an identifier (1–64 letters, digits, underscore or hyphen), not a filesystem path. For example, a test reference named office uses these paths:

    /etc/zirgozar/secrets/ikev2-office/identity.json
    /etc/zirgozar/secrets/ikev2-office/password

Create both directories with mode 0700 and the files with mode 0600, owned by root. The identity file contains only public binding data:

    {"server":"vpn.example.com","port":500,"username":"example","remote_id":"vpn.example.com","ca":""}

Use the actual server, port, user, explicit certificate identity and exact encoded CA field from the parsed configuration. An empty CA means the usual system roots; never use a wildcard identity for this mode. The password file contains only the password, with an optional final newline. Use a private local editor, not a command-line argument, shared link or environment variable. In LuCI select IKEv2, Username and local credential file, enter the reference and exact certificate identity, or use the equivalent public test link:

    ikev2://example:@vpn.example.com?id=vpn.example.com&credential_ref=office

The parser refuses mixed inline/file credentials, path traversal and wildcard identities. The IKEv2 helper checks the directory and file type, owner, modes, link count and size; it compares the local identity binding before reading the password, then supplies the password only to the existing strongSwan VICI connection setup. The administrator-controlled parent path must remain trusted. The existing certificate validation and cryptography consent policy still apply. The actual password is not embedded into the exported link or selected node record. For rotation replace the password atomically under mode 0600 and reconnect; no rebuild is needed. A missing, changed or invalid binding stops the connection. Inline EAP and PSK accounts remain supported unchanged.

## Optional separate IKEv2 PSK

Use an independent root-owned 0700 directory under the same secrets root, for example `ikev2-office-psk`. Put only a nonzero 64-digit hexadecimal PSK in its 0600 `psk` file and configure the same textual shared secret on the server. Generate it with a cryptographically secure random generator (32 random bytes), not a human-selected password. Store the identity binding in the separate 0600 `identity.json`:

    {"kind":"psk","server":"vpn.example.com","port":500,"remote_id":"vpn.example.com","local_id":"router.example.com"}

Choose the local-file PSK authentication option in LuCI or import a reference-only link:

    ikev2://vpn.example.com?id=vpn.example.com&local_id=router.example.com&credential_ref=office-psk&credential_kind=psk

The local resolver refuses mixed inline credentials, missing or wildcard identities, mismatched binding and weakly formatted PSKs. Both file-based IKEv2 modes exclude SHA-1 from their IKE and ESP proposal lists and require DH for CHILD_SA rekey. Some existing providers will require the legacy inline compatibility mode; no existing inline account changes. EAP-MSCHAPv2 remains a separate limitation. Rotating the PSK requires coordinating both endpoints, replacing the private file and reconnecting; no rebuild is needed.

## Optional separate WireGuard client credentials

A standalone, manually configured WireGuard client may use a local reference instead of embedding private keys in the UCI link. In the WireGuard form choose Authentication method / Local credential reference. Select that node explicitly in Basic Settings, not Auto. File-reference nodes are deliberately excluded from automatic measurement, subscription import, balancing, chains, shunt targets and full-profile export. Existing inline accounts continue to work. Use a standard WireGuard peer (not warp-plus).

The reference is 1–64 ASCII letters, digits, underscores or hyphens. For the reference `office`, provision a root-owned 0700 secrets directory and its root-owned 0700 `wireguard-office` child, with root-owned, single-link regular files of mode 0600:

    /etc/zirgozar/secrets/wireguard-office/identity
    /etc/zirgozar/secrets/wireguard-office/private.key
    /etc/zirgozar/secrets/wireguard-office/preshared.key

The last file is required only if Shared key from local credential file is enabled. Use a private local editor; never pass private key values as command-line arguments. Each key must be canonical nonzero Base64 for 32 bytes, with at most one final newline. The identity file contains the exact public reference link saved in UCI, excluding its #name fragment. Its endpoint, query spelling, order, and values must match exactly. For example, with a synthetic peer key:

    wireguard+file://office@vpn.example:51820?address=10.0.0.2%2F32&publickey=AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI%3D&psk_file=1

The local resolver refuses mixed inline credentials, duplicate or unsupported query fields, invalid paths, mismatched public configuration, missing keys, insecure permissions, and symbolic or multiply linked files. The secrets are not resolved by the subscription parser or ordinary node-record export. Only the fixed-selection and cached-selection validation paths request resolution. The selected engine configuration and private best.json still necessarily contain the actual key; this is not encrypted storage. The cache is marked and revalidated against the local files before a subsequent start, and a switch to Auto discards the marked selection. To rotate credentials, coordinate with the peer, atomically replace the private file with mode 0600, and restart or reapply the selection. An already-running connection is not revoked merely by changing or deleting a file; explicitly stop/restart it as part of key revocation. No existing inline key is automatically migrated or deleted.

## Recovery and limitations

Zirgozar configuration backup includes the public settings but deliberately does not include these separate secret files. Retain the key, password and binding in a separate encrypted recovery backup and restore them before enabling file mode on a replacement router. Old inline configurations and their backups remain supported; generated third-party core configuration may necessarily contain the selected key and is private. These are scoped opt-in improvements, not complete credential agility: Automatic and chained WireGuard profiles, other outbound node links and Amnezia metadata still require separate storage and migration work. No existing account is automatically converted or deleted.
