//! End-to-end tests: real daemon process, real SOCKS server, stub `uci` and
//! init scripts. Also exercises the transactional applier's failure paths.

use std::fs;
use std::io::{Read, Write};
use std::net::{Ipv4Addr, TcpListener};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use ed25519_dalek::{Signer, SigningKey};
use zirgozar_adaptive_engine::applier::{run_bounded, Platform, SystemPlatform};

const BIN: &str = env!("CARGO_BIN_EXE_zgz-adaptive");

fn tmp(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("zgz-e2e-{}-{name}", std::process::id()));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).expect("mkdir");
    fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)).expect("chmod");
    dir
}

fn script(path: &Path, body: &str) {
    fs::write(path, format!("#!/bin/sh\n{body}\n")).expect("write script");
    fs::set_permissions(path, fs::Permissions::from_mode(0o700)).expect("chmod");
}

/// A stateful `uci`: node in $D/node, staged value in $D/staged. Fault files:
/// commit.fail (commit exits 1), commit.partial (writes, then exits 1).
fn stubs(dir: &Path, initial: &str) -> (PathBuf, PathBuf) {
    fs::write(dir.join("node"), initial).expect("node");
    let uci = dir.join("uci");
    script(
        &uci,
        &format!(
            r#"D='{d}'
shift_q=""; [ "$1" = "-q" ] && shift
case "$1" in
 get) case "$2" in
   zirgozar.config.node) v="$(cat "$D/node")"; [ -f "$D/staged" ] && v="$(cat "$D/staged")"; [ -n "$v" ] && echo "$v"; [ -n "$v" ]; exit $? ;;
   zirgozar.a|zirgozar.b|zirgozar.c) exit 0 ;;
   *) exit 1 ;; esac ;;
 set) v="${{2#zirgozar.config.node=}}"; printf '%s' "$v" > "$D/staged" ;;
 revert) rm -f "$D/staged" ;;
 commit) [ -f "$D/commit.fail" ] && exit 1
   if [ -f "$D/staged" ]; then cp "$D/staged" "$D/node"; rm -f "$D/staged"; fi
   [ -f "$D/commit.partial" ] && exit 1; exit 0 ;;
esac
exit 0"#,
            d = dir.display()
        ),
    );
    let initd = dir.join("initd");
    script(
        &initd,
        &format!(
            r#"D='{d}'
echo "$1" >> "$D/initd.calls"
case "$1" in
 running) exit 0 ;;
 restart) [ -f "$D/restart.fail" ] && exit 1; exit 0 ;;
esac
exit 0"#,
            d = dir.display()
        ),
    );
    (uci, initd)
}

fn platform(dir: &Path, uci: PathBuf, initd: PathBuf) -> SystemPlatform {
    SystemPlatform {
        uci,
        initd,
        journal: dir.join("adaptive.node.journal"),
        restart_deadline: Duration::from_secs(5),
    }
}

fn node(dir: &Path) -> String {
    fs::read_to_string(dir.join("node"))
        .expect("node")
        .trim()
        .to_owned()
}

#[test]
fn applier_switches_commits_restarts_and_clears_its_journal() {
    let dir = tmp("apply-ok");
    let (uci, initd) = stubs(&dir, "a");
    let mut p = platform(&dir, uci, initd);
    assert_eq!(p.current_node().expect("node"), Some("a".into()));
    assert!(
        p.node_exists("b")
            && !p.node_exists("zzz")
            && !p.node_exists("config")
            && !p.node_exists("a;id")
    );
    assert!(p.tunnel_running());
    p.apply_switch(Some("a"), "b").expect("switch");
    assert_eq!(node(&dir), "b");
    assert!(!dir.join("adaptive.node.journal").exists());
    assert!(fs::read_to_string(dir.join("initd.calls"))
        .expect("calls")
        .contains("restart"));
    p.rollback(Some("a")).expect("rollback");
    assert_eq!(node(&dir), "a");
}

#[test]
fn applier_failed_restart_restores_the_previous_node_and_restarts_again() {
    let dir = tmp("apply-restart");
    let (uci, initd) = stubs(&dir, "a");
    fs::write(dir.join("restart.fail"), "").expect("fault");
    let mut p = platform(&dir, uci, initd);
    let err = p.apply_switch(Some("a"), "b").expect_err("restart fails");
    assert!(err.config_restored, "{err:?}");
    assert_eq!(node(&dir), "a");
    let calls = fs::read_to_string(dir.join("initd.calls")).expect("calls");
    assert_eq!(
        calls.matches("restart").count(),
        2,
        "restarted on the restored config too"
    );
    assert!(!dir.join("adaptive.node.journal").exists());
}

#[test]
fn applier_failed_commit_leaves_the_node_untouched_and_never_restarts_first() {
    let dir = tmp("apply-commit");
    let (uci, initd) = stubs(&dir, "a");
    fs::write(dir.join("commit.fail"), "").expect("fault");
    let mut p = platform(&dir, uci, initd);
    let err = p.apply_switch(Some("a"), "b").expect_err("commit fails");
    assert_eq!(node(&dir), "a");
    assert!(!dir.join("staged").exists(), "staged value reverted");
    assert!(
        err.config_restored,
        "nothing was committed, so the old config is intact: {err:?}"
    );
}

#[test]
fn applier_half_written_commit_with_failing_rollback_is_reported_and_recovered_later() {
    let dir = tmp("apply-partial");
    let (uci, initd) = stubs(&dir, "a");
    fs::write(dir.join("commit.partial"), "").expect("fault");
    let mut p = platform(&dir, uci, initd);
    let err = p.apply_switch(Some("a"), "b").expect_err("partial commit");
    assert!(
        !err.config_restored,
        "an unverified restore must not be claimed: {err:?}"
    );
    assert!(
        dir.join("adaptive.node.journal").exists(),
        "journal kept for recovery"
    );
    // The fault clears (e.g. after a reboot); start-up recovery restores it.
    fs::remove_file(dir.join("commit.partial")).expect("clear");
    let mut again = platform(&dir, dir.join("uci"), dir.join("initd"));
    assert_eq!(again.recover(), Ok(true));
    assert_eq!(node(&dir), "a");
    assert!(!dir.join("adaptive.node.journal").exists());
    assert_eq!(again.recover(), Ok(false));
}

#[test]
fn applier_rejects_injection_corrupt_journals_and_enforces_deadlines() {
    let dir = tmp("apply-inject");
    let (uci, initd) = stubs(&dir, "a");
    let mut p = platform(&dir, uci, initd);
    for evil in ["b;touch pwned", "$(id)", "../x", "", "a b"] {
        assert!(p.apply_switch(Some("a"), evil).is_err(), "{evil:?}");
    }
    assert!(!Path::new("pwned").exists());
    assert_eq!(node(&dir), "a");
    fs::write(dir.join("adaptive.node.journal"), "evil;command").expect("journal");
    assert!(p.recover().is_err(), "a corrupt journal is never replayed");
    let slow = dir.join("slow");
    script(&slow, "sleep 30");
    let started = Instant::now();
    assert!(run_bounded(&slow, &[], Duration::from_millis(200)).is_err());
    assert!(started.elapsed() < Duration::from_secs(5));
}

fn socks_server(accept_ok: bool) -> u16 {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let port = listener.local_addr().expect("addr").port();
    thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(mut s) = stream else { continue };
            let mut hello = [0_u8; 3];
            if s.read_exact(&mut hello).is_err() {
                continue;
            }
            let _ = s.write_all(&[5, 0]);
            let mut req = [0_u8; 10];
            if s.read_exact(&mut req).is_ok() {
                let _ = s.write_all(&[5, if accept_ok { 0 } else { 5 }, 0, 1, 0, 0, 0, 0, 0, 0]);
            }
        }
    });
    port
}

fn daemon(dir: &Path, port: u16, allowed: &str) -> std::process::Child {
    let (uci, initd) = (dir.join("uci"), dir.join("initd"));
    let run = dir.join("run");
    Command::new(BIN)
        .arg("run")
        .env("ZGZ_ADAPTIVE_ALLOWED", allowed)
        .env("ZGZ_ADAPTIVE_INTERVAL", "10")
        .env("ZGZ_ADAPTIVE_STATE", run.join("adaptive.state"))
        .env("ZGZ_ADAPTIVE_STATUS", run.join("adaptive.status.json"))
        .env("ZGZ_ADAPTIVE_SOCKS", format!("127.0.0.1:{port}"))
        .env("ZGZ_ADAPTIVE_TARGETS", format!("127.0.0.1:{port}"))
        .env("ZGZ_ADAPTIVE_UCI", uci)
        .env("ZGZ_ADAPTIVE_INITD", initd)
        .env("ZGZ_ADAPTIVE_KEYS", dir.join("no-keys"))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn daemon")
}

fn wait_for(path: &Path, needle: &str) -> String {
    let deadline = Instant::now() + Duration::from_secs(15);
    while Instant::now() < deadline {
        if let Ok(text) = fs::read_to_string(path) {
            if text.contains(needle) {
                return text;
            }
        }
        thread::sleep(Duration::from_millis(50));
    }
    panic!("timed out waiting for {needle:?} in {}", path.display());
}

fn term(child: &std::process::Child) {
    let _ = Command::new("kill")
        .arg("-TERM")
        .arg(child.id().to_string())
        .status();
}

#[test]
fn daemon_reports_normal_on_a_healthy_tunnel_persists_state_and_stops_cleanly() {
    let dir = tmp("daemon-ok");
    stubs(&dir, "a");
    let port = socks_server(true);
    let mut child = daemon(&dir, port, "a,b");
    let status = dir.join("run").join("adaptive.status.json");
    let text = wait_for(&status, "\"mode\":\"NORMAL\"");
    assert!(
        text.contains("\"schema\":1")
            && text.contains("\"active\":\"a\"")
            && text.contains("\"managed\":true"),
        "{text}"
    );
    wait_for(&dir.join("run").join("adaptive.state"), "ZGZAE1");

    // A second instance is refused (single-instance guard).
    let second = daemon(&dir, port, "a,b")
        .wait_with_output()
        .expect("second");
    assert!(!second.status.success());
    assert!(String::from_utf8_lossy(&second.stderr).contains("another zgz-adaptive instance"));

    // status-json is served from the status file.
    let out = Command::new(BIN)
        .arg("status-json")
        .env("ZGZ_ADAPTIVE_STATUS", &status)
        .output()
        .expect("status-json");
    assert!(String::from_utf8_lossy(&out.stdout).contains("\"mode\":\"NORMAL\""));

    term(&child);
    let exit = child.wait().expect("wait");
    assert!(exit.success(), "{exit:?}");
    let stopped = fs::read_to_string(&status).expect("status");
    assert!(stopped.contains("STOPPED"), "{stopped}");
    // After a restart the learned state is reloaded (reboot/restart recovery).
    let mut child = daemon(&dir, port, "a,b");
    wait_for(&status, "\"mode\":\"NORMAL\"");
    term(&child);
    let _ = child.wait();
    let learned = fs::read_to_string(dir.join("run").join("adaptive.state")).expect("state");
    assert!(learned.lines().any(|l| l.starts_with("a\t")), "{learned}");
}

#[test]
fn daemon_classifies_a_failing_tunnel_conservatively_without_switching_when_nothing_is_authorized_to_switch_to(
) {
    let dir = tmp("daemon-bad");
    stubs(&dir, "a");
    let port = socks_server(false);
    let mut child = daemon(&dir, port, "a");
    let status = dir.join("run").join("adaptive.status.json");
    let text = wait_for(&status, "\"last_failure\":{");
    assert!(text.contains("\"cause\":\"transport\""), "{text}");
    assert!(text.contains("\"mode\":\"DEGRADED\""), "{text}");
    term(&child);
    let _ = child.wait();
    assert_eq!(
        node(&dir),
        "a",
        "nothing to switch to, so nothing was changed"
    );
}

#[test]
fn cli_rejects_non_utf8_arguments_and_environment_without_panicking() {
    let weird = std::ffi::OsStr::from_bytes(&[0x66, 0xff, 0xfe]);
    let out = Command::new(BIN).arg(weird).output().expect("run");
    assert_eq!(
        out.status.code(),
        Some(1),
        "an error exit, not an abort signal"
    );
    assert!(String::from_utf8_lossy(&out.stderr).contains("UTF-8"));
    let out = Command::new(BIN)
        .args(["recommend", "-"])
        .env("ZGZ_ADAPTIVE_ALLOWED", weird)
        .output()
        .expect("run");
    assert_eq!(out.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&out.stderr).contains("UTF-8"));
    let out = Command::new(BIN)
        .arg("status")
        .env("ZGZ_ADAPTIVE_ALLOWED", "a")
        .env("ZGZ_ADAPTIVE_STATE", weird)
        .output()
        .expect("run");
    assert_eq!(out.status.code(), Some(1));
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

#[test]
fn signed_library_cli_installs_verifies_and_refuses_rollback_and_tampering() {
    let dir = tmp("library");
    let key = SigningKey::from_bytes(&[3; 32]);
    fs::write(
        dir.join("keys"),
        format!("k1 {} active\n", hex(key.verifying_key().as_bytes())),
    )
    .expect("keys");
    let sign = |manifest: &str| {
        let mut msg = b"zirgozar-profile-library-v1\n".to_vec();
        msg.extend_from_slice(manifest.as_bytes());
        hex(&key.sign(&msg).to_bytes())
    };
    let run = |manifest: &str, sig: &str, verb: &str| {
        fs::write(dir.join("m"), manifest).expect("m");
        fs::write(dir.join("s"), sig).expect("s");
        Command::new(BIN)
            .args(["library", verb])
            .arg(dir.join("m"))
            .arg(dir.join("s"))
            .env("ZGZ_ADAPTIVE_KEYS", dir.join("keys"))
            .env("ZGZ_ADAPTIVE_LIBDIR", dir.join("lib"))
            .output()
            .expect("run")
    };
    let v2 = "ZGZPL1\nversion=2\nkey=k1\nrevoke=bad\n";
    let out = run(v2, &sign(v2), "install");
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(String::from_utf8_lossy(&out.stdout).starts_with("installed\tversion=2"));
    let shown = Command::new(BIN)
        .args(["library", "show"])
        .env("ZGZ_ADAPTIVE_KEYS", dir.join("keys"))
        .env("ZGZ_ADAPTIVE_LIBDIR", dir.join("lib"))
        .output()
        .expect("show");
    assert!(String::from_utf8_lossy(&shown.stdout).contains("revoke=bad"));
    let v1 = "ZGZPL1\nversion=1\nkey=k1\n";
    assert!(
        !run(v1, &sign(v1), "install").status.success(),
        "downgrade refused"
    );
    let tampered = v2.replace("bad", "good");
    assert!(
        !run(&tampered, &sign(v2), "install").status.success(),
        "tampering refused"
    );
    let v3 = "ZGZPL1\nversion=3\nkey=k1\n";
    assert!(
        run(v3, &sign(v3), "verify").status.success(),
        "verify does not install"
    );
    assert!(String::from_utf8_lossy(
        &Command::new(BIN)
            .args(["library", "show"])
            .env("ZGZ_ADAPTIVE_KEYS", dir.join("keys"))
            .env("ZGZ_ADAPTIVE_LIBDIR", dir.join("lib"))
            .output()
            .expect("show")
            .stdout
    )
    .contains("version=2"));
}
