# Local adaptive reliability engine (v0.2)

> **Status of this section (v0.2):** the scorer below is now one component of a
> daemon (`zgz-adaptive run`) integrated with procd, UCI, rpcd/ubus and the
> existing Zirgozar node selection. Everything older in this file still holds
> unless it says "no daemon"; those statements describe v0.1 and are kept for
> history.

## Security maintenance (2026-12-08)

The signature dependency graph now requires `ed25519-dalek` 3.x and
`curve25519-dalek >=5.1,<6`, including the fix for **RUSTSEC-2026-0620**.
The direct curve constraint is a security floor, not a new networking runtime.
No advisory is ignored. Build/check/test CI uses the committed lockfile and
Dependabot checks Cargo updates weekly (reviewed PRs, not automatic deployment).
See [the repair report](../docs/ci-repair-2026-12-08.md) for tests and blockers.

`build-cross.sh` now returns failure if **any requested target** fails, does not
publish a checksum manifest on failure, and removes the failed target's stale
binary before retrying. MIPS remains unsupported by this driver; the formerly
mentioned `ZGZ_BUILD_MIPS` flag was not implemented and is not advertised.

## What v0.2 adds

| Module | Role |
| --- | --- |
| `collector` | Bounded probes: one SOCKS5 CONNECT through the tunnel per sample (x2); direct baseline, route and DNS probes only after a failure. Unavailable probes are *not* failures. |
| `classify` | Evidence-based verdict with confidence. Causes: local network, DNS, upstream outage, tunnel service, handshake timeout, transport, *probable* filtering (confidence capped at 800/1000), unknown. Only the last four can trigger a profile change. |
| `lib` scorer | EWMA, Bayesian reliability, deterministic UCB. A profile is promotable only with >=3 trials, >=2 successes, >=50% success and no 2-failure streak; exploration bonus is withheld from mostly-failing profiles. |
| `bandit` | Approximate Thompson-style selection: exact Beta draws via Gamma sums for small counts; normal approximation for larger counts (less accurate for skewed posteriors). Used only to order *untested* exploration candidates. |
| `cusum` | Integer CUSUM change-point detector (events only). |
| `machine` | NORMAL, DEGRADED, FAILOVER, VERIFYING, RECOVERING, SAFE_MODE with dwell, cooldown, bounded retries, exponential quarantine. Pure and unit-tested. |
| `supervisor` | Wires everything; resource-aware cadence with jitter and back-off; wear-aware persistence (flash at most every 6 h, never under pressure). |
| `applier` | The only mutator: sets `zirgozar.config.node` via journalled UCI transaction (stage, commit, read back, restart), verifies, restores and re-verifies on any failure, recovers an interrupted switch at start-up. No shell, fixed argv, hard deadlines. |
| `profiles` | Ed25519-signed declarative library: pinned keys, key revocation/rotation, anti-rollback floor, strict bounds, atomic install, `revoke` entries enforced by the supervisor. Data only, never code. |
| `resource` | MemAvailable/loadavg pressure levels: constrained (no exploration/learning/flash), critical (health check only, slower). |

Honest limitations (not hidden):

* **Not contextual.** No ISP/ASN/time-of-day features are collected, so nothing
  here is called contextual learning.
* **No isolated canary.** Zirgozar runs one tunnel; a switch is validated by
  switching, verifying with consecutive healthy probes, and rolling back. It is
  attempted only after *sustained* degradation, never to experiment while healthy.
* The adaptive unit is a Zirgozar **node** (`option node`). Fragment/DPI tuning
  stays in `zgz-dpi` (now a journalled, verified UCI transaction). Signed
  *presets* are parsed and validated but not auto-applied.
* No kernel/eBPF/XDP features, packet mutation or firewall changes.
* The engine does nothing until `enabled=1` **and** at least one
  `list profile` is configured; `explore` can be turned off.
* "Probable filtering" is never certain; one vantage point cannot prove it.
* MIPS: **not built** (Rust tier-3 target; no self-contained CRT objects, needs
  an OpenWrt SDK musl toolchain). It is not advertised.
* Not run on real hardware: no Google WiFi AC-1304 was available. ARM/AArch64
  binaries were only smoke-run under qemu (`version`). All RSS/CPU figures below
  are from an x86_64 host and must not be read as router numbers.

## Historical measurements (before the 2026-12-08 dependency upgrade)

These inherited measurements have **not** been revalidated for the new crypto
dependencies. Do not use them as current binary-size or router-budget evidence.
The original measurement environment was an x86_64 host, not the router.

* Binary size: armv7 540,428 B, aarch64 555,024 B, x86_64 671,064 B (stripped).
* Linkage: static, no `INTERP`, no `NEEDED` (checked with `readelf`).
* Daemon idle, 10 s base interval, 90 s window: RSS 700 kB (HWM 704 kB),
  1 thread, ~0 CPU ticks, startup to first status 65 ms.
  Flash writes: none (state is tmpfs; the flash copy is optional and batched).
* These are far under the 15 MB / 1 % targets *on x86_64*; the Cortex-A7 numbers
  remain to be measured on the device.

## Install (offline, idempotent)

```sh
# Build: adaptive-engine/build-cross.sh   (ARMv7 for Google WiFi AC-1304)
# Bundle: SHA256SUMS signed with usign + per-arch binary + package/zirgozar-adaptive/files/*
sh adaptive-engine/install.sh install --dir /path/to/bundle   # verifies usign signature + SHA-256
uci add_list zirgozar_adaptive.main.profile='node_a'          # explicit allowlist
uci add_list zirgozar_adaptive.main.probe_target='1.1.1.1:443'
uci set zirgozar_adaptive.main.enabled=1 && uci commit zirgozar_adaptive
/etc/init.d/zirgozar-adaptive restart
ubus call zirgozar-adaptive status        # mode, active profile, decision + confidence, last failure, events
```

Rollback: `install.sh rollback` (previous binary) or `install.sh uninstall`
(`--purge` also removes settings). Signed libraries:
`zgz-adaptive library verify|install <manifest> <sig>`.

---

# Local adaptive reliability scorer

## What this is (and is not)

`zgz-adaptive` is a small, offline Rust control-plane component for comparing
**already installed, explicitly authorized** Zirgozar profile identifiers from
observed outcomes. It uses bounded per-profile statistics, a quarter-weight
EWMA, a conservative reliability estimate, a UCB-style exploration term for
profiles that have already passed a minimum evidence threshold, and a switch
margin (hysteresis). It does not contain an LLM, contact a cloud service, probe
the network, generate or rewrite code, modify firewall rules, change UCI, or
restart a service. A recommendation is data, not an instruction to apply it.

The implementation deliberately does not add XDP/eBPF, packet mutation, fake
packets, or traffic shaping. Those require target-kernel and driver validation,
can break connectivity, and cannot be verified on this development host. The
existing Xray/sing-box data planes remain responsible for actual transport.

## Assumptions and risks (verified before implementation)

- The repository is the existing Zirgozar shell/OpenWrt project; no Rust crate
  or Cargo toolchain was present in this checkout before this addition.
- The available environment is Debian 12, x86_64, with about 4 GiB reported
  available RAM and a 21 GiB workspace filesystem. It is **not** the requested
  Google WiFi AC-1304 router, does not run OpenWrt, and has no `apk`, `opkg`,
  `rustc`, or `cargo` executable. This environment cannot verify router model,
  SoC, OpenWrt version, physical RAM, eMMC/overlay capacity, package ABI, or
  real router resource use.
- The supplied device details (IPQ4019, Cortex-A7, 512 MiB RAM, 4 GiB eMMC,
  OpenWrt 25.12.6) are treated as user-provided assumptions, not verified
  hardware facts. OpenWrt release/target compatibility must be confirmed on the
  actual router before installation.
- A Rust executable cannot safely be shipped or auto-installed here: no target
  OpenWrt toolchain, verified static binaries, signing key, signed manifest, or
  router is available. No prebuilt binary is committed and no install hook is
  enabled. This avoids presenting an unauthenticated or ABI-incompatible binary
  as a safe package.

## Commands

Build and test on a machine with Rust stable installed:

```sh
cd adaptive-engine
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test --all-targets
cargo build --release
```

Cargo uses `ed25519-dalek` (default features off) for signed profile libraries,
with a direct `curve25519-dalek` constraint to enforce the patched version floor. The release profile requests size optimization,
LTO, one codegen unit, panic-abort, and stripping. Actual binary size and RSS
must be measured from the resulting target binary; the requested size/RAM/CPU
budgets are goals, not measured results. Candidate Rust target triples include
`armv7-unknown-linux-musleabi` (the AC-1304 default), `aarch64-unknown-linux-musl`
and `armv7-unknown-linux-musleabihf`; their Rust standard
libraries, OpenWrt ABI compatibility, and static linking are not asserted here.
A matching OpenWrt SDK and cross-linker are required, and some triples may not
be supported by the chosen Rust release. The project CI builds and tests the
Rust crate on a hosted Linux runner; the OpenWrt package matrix validates
package builds, not execution on the requested router. The local audit
environment is Debian 12 on x86_64 (Linux 6.1), with about 3.8 GiB RAM visible
to this container and a 21 GiB workspace filesystem.
It has neither `apk` nor `opkg`, and is not an OpenWrt device. A host release
build measured 340,848 bytes, but `ldd` showed glibc dynamic dependencies; this
is **not** a static-musl target binary and does not demonstrate target size,
RSS, CPU, throughput or recovery-time budgets. No OpenWrt cross-target build or
router resource benchmark has been completed in this environment.

Example, using a RAM-backed state path:

```sh
export ZGZ_ADAPTIVE_STATE=/tmp/zirgozar-adaptive.state
export ZGZ_ADAPTIVE_ALLOWED=profile-a,profile-b
zgz-adaptive observe profile-a success 120 0 none
zgz-adaptive observe profile-b failure 3000 4000 timeout
zgz-adaptive recommend profile-b
zgz-adaptive explain profile-b
zgz-adaptive status
```

The state file is a strict, versioned, bounded TSV format under the chosen path;
updates are serialized with a bounded five-second Linux `flock` wait, written
to a mode-0600 unique temporary file, flushed, atomically renamed and followed
by a parent-directory sync. The persistent `.adaptive.flock` inode is never
unlinked; Linux releases the kernel lock automatically when a process exits,
including after SIGKILL, so stale directory locks cannot wedge future updates.
Observation loss values must be in the inclusive range 0–10000 basis points,
and inconsistent public API observations are rejected before changing state.
Both recommendations and status output are filtered against the current explicit
allowlist. The default is `/var/run/zirgozar/adaptive.state` (normally tmpfs, so
it does not wear flash and does not persist reboot-to-reboot). State and lock
files are opened with `O_NOFOLLOW`, validated using metadata from the opened
file descriptor, and reject unsafe ownership/permissions, malformed,
oversized, or unknown-version data. The caller must supply observations; the
component does not invent filtering classifications from insufficient
evidence.

## Integration boundary

The control plane is wired into Zirgozar's existing lifecycle:

* `package/zirgozar-adaptive` installs `/usr/libexec/zgz-adaptive` and a procd
  service (`zirgozar-adaptive.init`) that starts only when `enabled=1` and an
  explicit `list profile` allowlist is present, respawns on exit, and refuses a
  second instance via a kernel `flock`.
* The applier changes only `zirgozar.config.node`: journal the previous value,
  stage, commit once, read back, restart the tunnel, and restore + verify the
  previous value on any failure. An interrupted switch is recovered at start.
* A signed, declarative profile library (Ed25519, strict bounds, anti-rollback,
  key rotation/revocation) narrows the UCI allowlist. If a configured library
  fails verification the engine fails closed: it keeps the current connection
  and makes no autonomous switch until a valid library loads.
* Decisions are local: bounded EWMA scoring, real Thompson sampling over Beta
  posteriors for ordering exploration, one-sided CUSUM change detection, and a
  conservative evidence classifier that never reports filtering as certain.
* State lives on tmpfs and is batched to flash at most every six hours; learning
  and exploration pause under memory/CPU pressure.

Two supervisor binaries exist in this crate. `zgz-adaptive` (src/main.rs +
src/supervisor.rs) is the one the package installs and procd runs.
`zgz-adaptive-core` (src/bin/zgz-adaptive-core.rs + src/adaptive/) is an alternate
implementation preserved from a parallel line of development; it is compiled and
tested but is not installed by the package. They are not both run.

### Remaining limitations (stated honestly)

* No measurement on real IPQ4019 / Google WiFi AC-1304 hardware was performed in
  this environment; CPU/RSS/throughput figures must be benchmarked on the device.
* MIPS (`mips`/`mipsel-unknown-linux-musl`) is tier 3 in Rust and is not built or
  advertised by `build-cross.sh`; it needs nightly `-Zbuild-std`, `rust-src` and
  an OpenWrt SDK musl toolchain. Passing such a triple is rejected explicitly.
* `build-cross.sh` produces static musl binaries and CI uploads them as an
  artifact, but the `zirgozar-adaptive` package's `prebuilt/<arch>/` input is not
  yet folded into `release.yml`'s package matrix; the offline installer is the
  supported path until that wiring lands.
* Candidate verification is verify-after-switch with automatic rollback. A
  separate parallel canary tunnel is not available for every transport, so the
  conservative validate-then-promote method is used instead.
* No solution can guarantee reachability or evade every filtering technique.
  Test network-policy changes only on networks and profiles you are authorized
  to use.

## Hardening pass v0.3

Every defect below is repaired with a regression test or a CI gate that would
have caught it.

* `luci.zirgozar save_routing_setting` preserved the config mode with GNU-only
  `chmod --reference`, which BusyBox does not support; every routing save failed
  on a real router with "Could not save settings". It now reads the mode with
  `stat -c '%a'` and applies it numerically.
* `store.rs` used the asm-generic `O_NONBLOCK`, which is `O_NOCTTY` on MIPS: a
  FIFO planted at the state path could block `open` forever there. The flag is
  now chosen per `target_arch` (`0o200` on the MIPS targets, `0o4000`
  elsewhere) and unit-tested.
* `build-cross.sh` defaulted to the hard-float `musleabihf` ABI while the
  AC-1304 runs `muslgnueabi` (soft-float EABI); it now defaults to `musleabi`,
  matching `.cargo/config.toml` and the platform, and still accepts `musleabihf`.
* A torn or interrupted signed-library install previously left the daemon
  running with no library restrictions (fail-open). The engine now records the
  failure (`set_library_broken(true)`), refuses autonomous switches while it
  lasts, and reports `"library_broken":true` in the status document.
* CI runs the transactional-DPI, trend and aether-state/lock shell suites, the
  cross-build failure suite, the dependency-floor check and the installer suite;
  `cargo fmt --check` is the first gate, because the previous pass shipped a
  hand-reflowed line that failed it.
* The `rust` job builds with `--locked` everywhere, so a dependency change must
  arrive with its lockfile, and `cargo check` runs before the lints.

## Explainable recommendations

`recommend` names a profile; `explain` shows why. It prints one row per retained
profile with the evidence behind it, and a verdict derived from the same decision
function, so an explanation can never disagree with the decision it describes:

```sh
$ zgz-adaptive explain node-b
profile  trials  successes  latency_ewma_ms  loss_basis_points  failure_streak  promotable  score_milli  verdict
node-a   6       6          95               0                  0               true        158616       outranked
node-b   4       3          180              250                1               true        121314       kept-incumbent
node-c   1       1          40               0                  0               false       -1000        insufficient-evidence
```

The verdicts are `chosen`, `kept-incumbent` (the incumbent is within the
hysteresis margin, so nothing changes), `outranked` (scored, but did not win),
`insufficient-evidence` (too few trials, or a failure streak) and `untested`.
Explaining is read-only: it takes no lock and writes nothing.
