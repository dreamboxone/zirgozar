# Credential storage review

The Silver credential agility requirement concerns separate credential/key files and replacement without recompilation, not simply restrictive file permissions. This is an implementation review plan, not a claim of compliance.

## Confirmed storage paths requiring review

- The Amnezia Go helper stores account JSON in /etc/zirgozar/amnezia by default. Its account includes the private key, provider configuration, profile, expiry and installation identity. saveAccount uses a temporary file with mode 0600 and rename; the file still mixes secrets and metadata.
- The main package stages /etc/config/zirgozar, /etc/config/zirgozar_clients and /etc/config/zirgozar_server. The server config is initially installed with restricted permissions in the shared staging function. The APK/IPK finalizers previously reset its mode to 0644; preserve the intended 0600 after mode normalization and test fresh APK installation and the IPK archive. Deployed existing configurations and other credentials still require review.
- The existing [cryptography documentation](cryptography.md) identifies outbound credentials, server keys, HAProxy password verifiers and backups as sensitive. The [package builder](../../build/packages.inc.sh) preserves configurations across upgrades; any migration must preserve its recovery behavior.

## Proposed acceptance conditions

Inventory secret-bearing UCI fields, subscription URLs, node JSON, native VPN profiles, Amnezia accounts, runtime files, generated engine configuration, logs and backup archives. Distinguish public identifiers and password verifiers from actual secret values.

Introduce separately stored credentials with restricted ownership and permissions, validated references, atomic replacement and deterministic recovery. Review authorized RPC access and ensure unauthenticated callers cannot resolve the references. Generated third-party configuration may require secret material at execution time; constrain its lifetime and access and document upstream limitations.

Test upgrade from existing releases, missing or malformed credential files, credential rotation without recompilation, backup and restore, rollback, concurrent service operations and accidental disclosure. Avoid printing secrets in CI; use synthetic fixtures. No automatic deletion of legacy credentials until migration has been verified and a recovery path exists.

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
