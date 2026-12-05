//! sisctl — the SIS estate operations CLI.
//!
//! v0.1: read-only. `chores` reads the ops-chore markers from VictoriaMetrics
//! (via the NAS, the only host that can route to the monitoring data_net),
//! `status` sweeps the fleet. Everything else lands in later versions.

use anyhow::{bail, Context, Result};
use clap::Parser as _;
use std::process::Command;

const NAS: &str = "truenas_admin@192.168.0.110";
const NAS_KEY: &str = "~/.ssh/id_ed25519_ferro_test";
const VM_QUERY: &str = "http://172.16.7.200:8428/api/v1/query";

fn ssh_nas(script: &str) -> Result<String> {
    let key = shellexpand_key(NAS_KEY)?;
    let out = Command::new("ssh")
        .args([
            "-o",
            "StrictHostKeyChecking=no",
            "-o",
            "BatchMode=yes",
            "-o",
            "IdentitiesOnly=yes",
            "-i",
            &key,
            NAS,
            script,
        ])
        .output()
        .context("ssh to the NAS failed")?;
    if !out.status.success() {
        bail!("ssh to the NAS failed: {}", String::from_utf8_lossy(&out.stderr));
    }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

fn shellexpand_key(p: &str) -> Result<String> {
    if let Some(rest) = p.strip_prefix("~/") {
        let home = std::env::var("HOME").context("HOME unset")?;
        return Ok(format!("{home}/{rest}"));
    }
    Ok(p.into())
}

/// Query VictoriaMetrics through the NAS (the data_net is not routable
/// from the workstation — every VM query rides the NAS ssh).
fn vm_query(query: &str) -> Result<Vec<(String, f64)>> {
    let script = format!("timeout 8 curl -s '{VM_QUERY}?query={}'", urlencode(query));
    let body = ssh_nas(&script)?;
    let v: serde_json::Value =
        serde_json::from_str(&body).with_context(|| format!("bad JSON from VM: {body}"))?;
    let mut out = Vec::new();
    for r in v["data"]["result"].as_array().cloned().unwrap_or_default() {
        let metric = r["metric"].as_object().cloned().unwrap_or_default();
        let name = metric
            .get("__name__")
            .and_then(|v| v.as_str())
            .unwrap_or("?")
            .to_string();
        let val = r["value"][1].as_str().and_then(|s| s.parse::<f64>().ok());
        if let Some(val) = val {
            out.push((name, val));
        }
    }
    Ok(out)
}

fn urlencode(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char)
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn cmd_chores() -> Result<()> {
    let markers = [
        "sis_journal_export_last_success",
        "sis_config_offsite_last_success",
        "sis_backup_offsite_last_success",
        "sis_restore_drill_last_success",
    ];
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)?
        .as_secs();
    let mut bad = 0;
    for m in markers {
        let q = format!("max({m})");
        let rows = vm_query(&q)?;
        match rows.first() {
            Some((_, ts)) => {
                let age = now - *ts as u64;
                let state = if age > 30 * 3600 { "STALE" } else { "ok" };
                println!("{m}: {age}s ago [{state}]");
                if state == "STALE" {
                    bad += 1;
                }
            }
            None => {
                println!("{m}: NO DATA");
                bad += 1;
            }
        }
    }
    let witness = vm_query("max(sis_vm_query_ok)")?;
    match witness.first() {
        Some((_, 1.0)) => println!("sis_vm_query_ok: 1 [ok]"),
        _ => {
            println!("sis_vm_query_ok: FAILING — the NAS cannot reach VictoriaMetrics");
            bad += 1;
        }
    }
    if bad > 0 {
        bail!("{bad} ops-chore marker(s) stale or missing");
    }
    Ok(())
}

fn cmd_status() -> Result<()> {
    let nas = ssh_nas("uptime; sudo midclt call system.version 2>/dev/null | head -c 40; echo; sudo docker ps --format '{{.Names}}' | wc -l")?;
    println!("=== NAS ===\n{nas}");
    let h01 = Command::new("ssh")
        .args([
            "-o",
            "StrictHostKeyChecking=no",
            "-o",
            "BatchMode=yes",
            "-o",
            "IdentitiesOnly=yes",
            "-i",
            &shellexpand_key("~/.config/opencode/keys/hosting01-deploy-ed25519")?,
            "root@192.168.0.120",
            "uptime; qm list | tail -n +2 | wc -l",
        ])
        .output()
        .context("ssh to hosting01 failed")?;
    println!(
        "=== hosting01 ===\n{}",
        String::from_utf8_lossy(&h01.stdout)
    );
    Ok(())
}

fn main() -> Result<()> {
    let cli = Commands::parse();
    match cli {
        Commands::Chores => cmd_chores(),
        Commands::Status => cmd_status(),
    }
}

#[derive(clap::Parser)]
#[command(name = "sisctl", about = "SIS estate operations CLI", version)]
enum Commands {
    /// Ops-chore freshness from the VictoriaMetrics markers
    Chores,
    /// Fleet status sweep
    Status,
}
