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

There are no Cargo dependencies. The release profile requests size optimization,
LTO, one codegen unit, panic-abort, and stripping. Actual binary size and RSS
must be measured from the resulting target binary; the requested size/RAM/CPU
budgets are goals, not measured results. Candidate Rust target triples include
`armv7-unknown-linux-musleabihf`, `aarch64-unknown-linux-musl`,
`mipsel-unknown-linux-musl`, and `mips-unknown-linux-musl`; their Rust standard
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

The existing package has well-established shell, UCI, procd, Xray and sing-box
interfaces. This crate is not wired into the service lifecycle or the DPI
`auto` path yet. A production integration must first provide:

1. an OpenWrt SDK/toolchain matching each supported ABI and static libc;
2. a reviewed mapping from profile IDs to existing, valid configurations;
3. canary verification and transactional rollback using Zirgozar's existing
   configuration and service APIs;
4. authenticated, signed profile/update metadata with a project-controlled
   verification key and a key-rotation/revocation policy;
5. real target measurements and device-level failure/recovery tests.

Until those gates exist, this component only produces a local recommendation.
It cannot guarantee reachability or evade all filtering techniques. Test
network-policy changes only on networks and profiles you are authorized to use.
