# Untrusted input validation inventory

This is a work in progress, not a claim that the Silver input-validation
criterion is met. It records reviewed boundaries and outstanding work at the
current development snapshot. The affected changes and evidence are local
until merged into the public repository.

| Boundary | Current checks and regression evidence | Remaining work |
| --- | --- | --- |
| Backup archive | `zgz-router` checks member types, complete member names and duplicate normalized paths against the restore allowlist before extracting; `test/test-backup.sh` checks foreign paths, symlinks, an extra routing-data directory, duplicate regular files and a whitespace-prefixed name. The duplicate fixture and full suite passed with GNU and BusyBox tar in WSL; removing the duplicate check made both runs fail. | Review archive size calculation and race resistance; validate all restored settings and optional account files. |
| RPC envelope and nested JSON | `luci.zirgozar` checks parser exit status before loading action, node origins, node export, WARP, connectivity and geoview requests, and nested routing, custom-site, Amnezia challenge and Aether scan inputs. `test/test-routing-input.sh` exercises malformed inputs with OpenWrt SDK jshn and BusyBox ash in WSL. `test/test-nodes-reload.sh` checks invalid action input cannot change selection or queue reload. | Review every RPC field and action argument for type, range and authorization; test on the shipped router environment. |
| Immediate routing settings | `save_routing_setting` uses an explicit key allowlist, validates scalar types and values, and validates game domains. `test/test-routing-input.sh` covers invalid `block_quic` types. The complete `test/test-routing-settings.sh` passed with real UCI and jshn on an isolated OpenWrt 25.12.6 x86-64 QEMU snapshot in WSL, including persistence and rejected scalar types. | Review concurrent and interrupted writes and repeat on other supported OpenWrt versions and router architectures. |
| WireGuard server configuration | `zgz-server` validates key shape, addresses and peer settings. `test/test-server-wireguard.py` checks invalid keys, schema rejection and migration failure preservation in WSL. | Map every UCI field, reference, peer collection and backend output to validation and negative tests; review authorization and error handling. |
| Links and subscription imports | `zgz-parse` parses supported schemes and applies host and text checks. `test/test-config.sh` covers representative malformed hosts and parser cases. | Inventory every supported format and protocol field, decoding stage, limits and negative test; arbitrary native profiles need separate treatment. |
| Amnezia JSON documents | Subscription exports, nested `last_config`, provider responses, relay lists and stored accounts pass a structural JSON validator before decoding. It rejects duplicate field names (including escaped equivalents), invalid UTF-8 bytes, trailing documents, depth above 32 and more than 20,000 values. `tools/amnezia/json_validation_test.go` covers malformed and excessive structure plus actual subscription, account and nested-profile paths; `go test -race ./...` passed in WSL. | Complete field-level schemas, decoded profile validation and account credential separation remain to be reviewed. |
| External archives and engine output | Some installers extract explicitly named members; other paths consume tool output. | Inventory all download, extraction and output consumers, validate names, types, sizes, schemas and errors, and add tests for each applicable boundary. |

The action envelope requires a string action name and rejects scalar or
container arguments of the wrong type. A missing or null optional argument
becomes an empty string and still passes through the chosen action's own
validation. These cases are exercised with real SDK jshn in WSL.

The node-origins `tags`, node-config/WARP `sid`, Geo View `action` and
`value`, and connectivity `url` fields now require strings before their
backend is used. The actual-jshn branch of `test/test-routing-input.sh`
rejects numeric, boolean, null, array and object values for each field.
It passed in WSL using the SDK host jshn and BusyBox ash; the accompanying
node-reload suite passed 41 checks. The host test without `ZGZ_JSHN_SH`
does not exercise this branch and must not be cited as equivalent evidence.

The table does not cover every action, UCI setting, native profile or tool
output. Completion requires an exhaustive field-level inventory, fixes and
negative tests, including deployment-specific paths and upgrade/restore
behavior, before updating the OpenSSF status.
