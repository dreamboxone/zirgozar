use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use zirgozar_adaptive_engine::MAX_PROFILES;

fn state_path(label: &str) -> (PathBuf, PathBuf) {
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("system clock after epoch")
        .as_nanos();
    let root = std::env::temp_dir().join(format!(
        "zgz-adaptive-{label}-{}-{nonce}",
        std::process::id()
    ));
    fs::create_dir_all(&root).expect("create isolated state directory");
    (root.clone(), root.join("state"))
}

fn observe(state: &Path, profile: &str) -> std::process::Child {
    Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", state)
        .env("ZGZ_ADAPTIVE_ALLOWED", profile)
        .args(["observe", profile, "success", "100", "0", "none"])
        .stdout(Stdio::null())
        .spawn()
        .expect("start local observation command")
}

#[test]
fn concurrent_observations_are_not_lost() {
    let (root, state) = state_path("concurrent");
    let mut children = Vec::new();
    for _ in 0..8 {
        children.push(observe(&state, "authorized-profile"));
    }
    for mut child in children {
        assert!(child.wait().expect("wait for observation").success());
    }
    let contents = fs::read_to_string(&state).expect("state file written");
    assert!(contents.contains("authorized-profile\t8\t8\t100\t0\t0\n"));
    assert!(!root.join(".adaptive.lock").exists());
    fs::remove_dir_all(root).expect("remove test fixture");
}

#[test]
fn loss_above_basis_point_range_is_rejected() {
    let (root, state) = state_path("loss-range");
    let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", &state)
        .env("ZGZ_ADAPTIVE_ALLOWED", "authorized-profile")
        .args([
            "observe",
            "authorized-profile",
            "success",
            "100",
            "10001",
            "none",
        ])
        .output()
        .expect("run loss range validation case");
    assert!(!result.status.success());
    assert!(!state.exists());
    assert!(!root.join(".adaptive.lock").exists());
    fs::remove_dir_all(root).expect("remove test fixture");
}

#[test]
fn status_hides_profiles_removed_from_the_allowlist() {
    let (root, state) = state_path("status-allowlist");
    fs::write(
        &state,
        "ZGZAE1\nauthorized-profile\t3\t3\t100\t0\t0\nrevoked-profile\t3\t0\t200\t10000\t3\n",
    )
    .expect("write fixture state");
    let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", &state)
        .env("ZGZ_ADAPTIVE_ALLOWED", "authorized-profile")
        .arg("status")
        .output()
        .expect("run status command");
    assert!(result.status.success());
    let output = String::from_utf8(result.stdout).expect("status is UTF-8");
    assert!(output.contains("authorized-profile"));
    assert!(!output.contains("revoked-profile"));
    fs::remove_dir_all(root).expect("remove test fixture");
}

#[test]
fn status_rejects_symlinked_and_oversized_state() {
    let (root, state) = state_path("state-bounds");
    let target = root.join("target-state");
    let valid = "ZGZAE1\nauthorized-profile\t3\t3\t100\t0\t0\n";
    fs::write(&target, valid).expect("write protected state target");
    #[cfg(unix)]
    std::os::unix::fs::symlink(&target, &state).expect("create state symlink");

    #[cfg(unix)]
    {
        let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
            .env("ZGZ_ADAPTIVE_STATE", &state)
            .env("ZGZ_ADAPTIVE_ALLOWED", "authorized-profile")
            .arg("status")
            .output()
            .expect("run symlink state case");
        assert!(!result.status.success());
        assert_eq!(
            fs::read_to_string(&target).expect("read protected target"),
            valid
        );
        fs::remove_file(&state).expect("remove test symlink");
    }

    fs::write(&state, vec![b'x'; 16 * 1024 + 1]).expect("write oversized state");
    let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", &state)
        .env("ZGZ_ADAPTIVE_ALLOWED", "authorized-profile")
        .arg("status")
        .output()
        .expect("run oversized state case");
    assert!(!result.status.success());
    assert!(!root.join(".adaptive.lock").exists());
    fs::remove_dir_all(root).expect("remove test fixture");
}

#[test]
fn allowlist_size_and_profile_count_are_bounded() {
    let (root, state) = state_path("allowlist-bounds");
    let maximum = (0..MAX_PROFILES)
        .map(|index| format!("profile-{index}"))
        .collect::<Vec<_>>()
        .join(",");
    let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", &state)
        .env("ZGZ_ADAPTIVE_ALLOWED", maximum)
        .arg("status")
        .output()
        .expect("run maximum allowlist case");
    assert!(result.status.success());

    let too_many = (0..=MAX_PROFILES)
        .map(|index| format!("profile-{index}"))
        .collect::<Vec<_>>()
        .join(",");
    let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", &state)
        .env("ZGZ_ADAPTIVE_ALLOWED", too_many)
        .arg("status")
        .output()
        .expect("run over-count allowlist case");
    assert!(!result.status.success());
    assert!(String::from_utf8_lossy(&result.stderr).contains("profile count exceeds"));
    assert!(!state.exists());
    assert!(!root.join(".adaptive.lock").exists());

    let oversized = "a".repeat(zirgozar_adaptive_engine::MAX_PROFILES * 49 + 1);
    let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", &state)
        .env("ZGZ_ADAPTIVE_ALLOWED", oversized)
        .arg("status")
        .output()
        .expect("run oversized allowlist case");
    assert!(!result.status.success());
    assert!(String::from_utf8_lossy(&result.stderr).contains("size limit"));
    assert!(!state.exists());
    assert!(!root.join(".adaptive.lock").exists());
    fs::remove_dir_all(root).expect("remove test fixture");
}

#[test]
fn invalid_observation_does_not_create_state_or_lock() {
    let (root, state) = state_path("invalid");
    let result = Command::new(env!("CARGO_BIN_EXE_zgz-adaptive"))
        .env("ZGZ_ADAPTIVE_STATE", &state)
        .env("ZGZ_ADAPTIVE_ALLOWED", "authorized-profile")
        .args([
            "observe",
            "../escape",
            "success",
            "not-a-number",
            "0",
            "none",
        ])
        .output()
        .expect("run validation case");
    assert!(!result.status.success());
    assert!(!state.exists());
    assert!(!root.join(".adaptive.lock").exists());
    fs::remove_dir_all(root).expect("remove test fixture");
}
