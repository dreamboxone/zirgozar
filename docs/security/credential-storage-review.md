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

No runtime migration is introduced by this document. The crypto_credential_agility criterion remains unverified until the implementation and supported workflows satisfy the requirement.
