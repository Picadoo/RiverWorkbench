//! Non-blocking background execution for native `SIAM_cli.exe` and sandboxed `ras-cli` / HEC-RAS runs.
//! Guarantees zero mutation of read-only `examples/` or `install/`.

use crate::discovery::WorkspaceEnv;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::mpsc::{self, Receiver};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone)]
pub struct SiamReachRow {
    pub name: String,
    pub local_supply_tpy: f64,
    pub upstream_in_tpy: f64,
    pub capacity_tpy: f64,
    pub outflow_tpy: f64,
    pub local_balance_tpy: f64,
}

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub struct SiamRunResult {
    pub source_path: String,
    pub supply_scale: f64,
    pub reaches: Vec<SiamReachRow>,
    pub total_supply_tpy: f64,
    pub total_washload_tpy: f64,
    pub total_bed_material_tpy: f64,
    pub mass_bal_rel_err: f64,
    pub aggrading_count: usize,
    pub degrading_count: usize,
    pub elapsed_ms: f64,
}

pub type RunOutcome = Result<PathBuf, String>;

#[derive(Clone, Copy)]
pub enum RunMode {
    Plan,
    HydraulicsOnly,
    Coupled,
}

fn background_command(executable: &Path) -> Command {
    let mut command = Command::new(executable);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        command.creation_flags(CREATE_NO_WINDOW);
    }
    command
}

/// Run native `SIAM_cli.exe` synchronously (typically ~10 ms) on a `.SiamInput` or `.json` file,
/// optionally scaling local sediment supplies for instant interactive scenario comparison.
pub fn run_siam_native(
    env: &WorkspaceEnv,
    input_path: &Path,
    supply_scale: f64,
) -> Result<SiamRunResult, String> {
    let siam_exe = env
        .siam_exe
        .as_ref()
        .ok_or_else(|| "SIAM_cli.exe not found in reconstructed/tools/siam/bin/".to_string())?;
    let t0 = Instant::now();

    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp_dir = std::env::temp_dir().join(format!("hecras_studio_siam_{stamp}"));
    std::fs::create_dir_all(&tmp_dir).map_err(|e| e.to_string())?;

    let is_json = input_path
        .extension()
        .and_then(|s| s.to_str())
        .map(|s| s.eq_ignore_ascii_case("json"))
        .unwrap_or(false);

    let json_base = if is_json {
        input_path.to_path_buf()
    } else {
        let imp_json = tmp_dir.join("imported.json");
        let importer = env
            .repo_root
            .join("reconstructed")
            .join("tools")
            .join("siam")
            .join("src")
            .join("siam_from_ras.py");
        let out = background_command(&env.python_exe)
            .arg(&importer)
            .arg("--siam-input")
            .arg(input_path)
            .arg("--out")
            .arg(&imp_json)
            .output()
            .map_err(|e| format!("Failed invoking siam_from_ras.py: {e}"))?;
        if !out.status.success() || !imp_json.is_file() {
            return Err(format!(
                "SIAM import failed: {}",
                String::from_utf8_lossy(&out.stderr)
            ));
        }
        imp_json
    };

    let effective_input = if (supply_scale - 1.0).abs() > 1e-6 {
        let raw = std::fs::read_to_string(&json_base).map_err(|e| e.to_string())?;
        let mut val: serde_json::Value =
            serde_json::from_str(&raw).map_err(|e| format!("Invalid SIAM JSON: {e}"))?;
        scale_siam_json_supplies(&mut val, supply_scale)?;
        let scaled = tmp_dir.join("scaled_input.json");
        std::fs::write(&scaled, serde_json::to_string_pretty(&val).unwrap())
            .map_err(|e| e.to_string())?;
        scaled
    } else {
        json_base
    };

    let out_json = tmp_dir.join("siam_out.json");
    let output = background_command(siam_exe)
        .arg("run")
        .arg(&effective_input)
        .arg("--out-json")
        .arg(&out_json)
        .output()
        .map_err(|e| format!("Failed running SIAM_cli.exe: {e}"))?;

    let parsed_res = if output.status.success() && out_json.is_file() {
        let txt = std::fs::read_to_string(&out_json).map_err(|e| e.to_string())?;
        parse_siam_output_json(&txt, input_path, supply_scale, t0.elapsed().as_secs_f64() * 1000.0)
    } else {
        let err = format!(
            "SIAM_cli.exe failed (rc={:?}): {} {}",
            output.status.code(),
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
        Err(err)
    };

    let _ = std::fs::remove_dir_all(&tmp_dir);
    parsed_res
}

fn scale_siam_json_supplies(val: &mut serde_json::Value, scale: f64) -> Result<(), String> {
    if !scale.is_finite() || scale < 0.0 {
        return Err("来沙系数必须是非负数".into());
    }
    let reaches = val["reaches"].as_array_mut().ok_or("缺少河段数据")?;
    for reach in reaches {
        if let Some(loads) = reach.get_mut("local_supply_tpy").and_then(|v| v.as_array_mut()) {
            for load in loads {
                *load = serde_json::json!(load.as_f64().ok_or("分粒径来沙量无效")? * scale);
            }
        }
        // The SIAM engine multiplies each named source's grain loads by this factor once.
        if let Some(sources) = reach.get_mut("local_sources").and_then(|v| v.as_array_mut()) {
            for source in sources {
                if !source.is_object() {
                    return Err("泥沙来源格式无效".into());
                }
                let multiplier = source.get("multiplier").and_then(|v| v.as_f64()).unwrap_or(1.0);
                source["multiplier"] = serde_json::json!(multiplier * scale);
            }
        }
    }
    Ok(())
}

fn parse_siam_output_json(
    txt: &str,
    source_path: &Path,
    supply_scale: f64,
    elapsed_ms: f64,
) -> Result<SiamRunResult, String> {
    let v: serde_json::Value =
        serde_json::from_str(txt).map_err(|e| format!("Failed parsing SIAM JSON: {e}"))?;

    let summary = &v["network_summary"];
    if summary["nan_count"].as_u64().unwrap_or(0) > 0 {
        return Err("泥沙计算含无效数值".into());
    }
    let rows = v["reaches"].as_array().filter(|v| !v.is_empty()).ok_or("缺少河段计算结果")?;
    // The native executable reports short tons even for SI input. Display metric tonnes.
    let tonnes = match v["units"].as_str() {
        Some("US_short_tons_per_year") => 0.90718474,
        Some("metric_tons_per_year") => 1.0,
        _ => return Err("无法确定输沙量单位".into()),
    };
    let load = |row: &serde_json::Value, key: &str| {
        row[key].as_f64().map(|x| x * tonnes).ok_or_else(|| format!("缺少输沙量字段 {key}"))
    };
    let mut reaches = Vec::with_capacity(rows.len());
    for (index, item) in rows.iter().enumerate() {
        let name = item["name"].as_str().filter(|name| !name.trim().is_empty())
            .map(str::to_owned).unwrap_or_else(|| format!("河段 {}", index + 1));
        reaches.push(SiamReachRow {
            name,
            local_supply_tpy: load(item, "local_supply_tpy")?,
            upstream_in_tpy: load(item, "upstream_delivery_tpy")?,
            capacity_tpy: load(item, "annual_cap_tpy")?,
            outflow_tpy: load(item, "downstream_delivery_tpy")?,
            local_balance_tpy: load(item, "local_balance_tpy")?,
        });
    }
    let total_supply = load(summary, "total_local_supply_tpy")?;
    let total_wash = load(summary, "total_wash_out_tpy")?;
    let total_bed = load(summary, "total_bed_out_tpy")?;
    let aggrading_count = reaches
        .iter()
        .filter(|r| r.local_balance_tpy > 1e-3)
        .count();
    let degrading_count = reaches
        .iter()
        .filter(|r| r.local_balance_tpy < -1e-3)
        .count();

    let mass_bal_rel_err = summary["mass_bal_rel_err"].as_f64().ok_or("缺少泥沙收支误差")?;

    Ok(SiamRunResult {
        source_path: source_path.to_string_lossy().into_owned(),
        supply_scale,
        reaches,
        total_supply_tpy: total_supply,
        total_washload_tpy: total_wash,
        total_bed_material_tpy: total_bed,
        mass_bal_rel_err,
        aggrading_count,
        degrading_count,
        elapsed_ms,
    })
}

/// Spawn a non-blocking sandboxed HEC-RAS run via `reconstructed/ras_cli/main.py run`,
/// strictly writing into an isolated temp directory (never touching `examples/`).
pub fn spawn_sandbox_run(
    env: WorkspaceEnv,
    project_path: PathBuf,
    plan_ext: Option<String>,
    threads: usize,
    mode: RunMode,
) -> Receiver<RunOutcome> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let stamp = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos();
        let sandbox = std::env::temp_dir().join(format!("hecras_studio_{}_{stamp}", std::process::id()));
        let cli = env.repo_root.join("reconstructed/ras_cli/main.py");
        let mut cmd = background_command(&env.python_exe);
        cmd.arg("-B").arg(cli).arg("run").arg(project_path)
            .arg("--sandbox").arg(&sandbox).arg("--json")
            .current_dir(&env.repo_root)
            .env("PYTHONIOENCODING", "utf-8")
            .env("RAS_THREADS", threads.to_string());
        if matches!(mode, RunMode::HydraulicsOnly) {
            cmd.args(["--engine", "unsteady"]);
        }
        if let Some(plan) = plan_ext {
            cmd.arg("--plan").arg(plan);
        }
        let result = match cmd.output() {
            Ok(out) => result_file(&sandbox, out.status.success(), &out.stdout),
            Err(_) => Err("无法启动计算程序，请检查工作台安装目录".into()),
        };
        let _ = tx.send(result);
    });
    rx
}

fn result_file(sandbox: &Path, success: bool, output: &[u8]) -> RunOutcome {
    let response: serde_json::Value = serde_json::from_slice(output)
        .map_err(|_| "未收到完整的计算结果，请检查工程文件后重试")?;
    if !success || response["ok"] != true {
        if response["error"]["code"] == "INVALID_2D_HYDROGRAPH" {
            let name = response["error"]["details"]["boundary"].as_str()
                .map(str::trim)
                .filter(|s| !s.is_empty() && !s.contains(['\u{fffd}', '\n', '\r']))
                .map(|s| format!("边界“{s}”"))
                .unwrap_or_else(|| "二维边界".to_owned());
            return Err(format!("{name}的过程线有误，请检查时间顺序和流量、水位是否缺失。"));
        }
        if response["error"]["code"] == "INVALID_MANNING_SECTION" {
            if let Some(section) = response["error"]["details"]["section"].as_u64() {
                return Err(format!("请检查第 {section} 个断面的曼宁糙率，过水分区的糙率必须大于零。"));
            }
        }
        if let Some(seconds) = response["error"]["details"]["simulation_seconds"].as_f64() {
            let time = crate::ffi::elapsed_label(seconds);
            return Err(format!("{time}，水位未收敛，计算已停止。"));
        }
        let message = match response["error"]["code"].as_str() {
            Some("INVALID_2D_GATE_GEOMETRY") =>
                "请核对闸门名称，并检查每条闸孔中心线的两端是否分别落在上游和下游网格内。",
            Some("UNSUPPORTED_REACH_TRANSFER") =>
                "此方案包含河段间侧堰分流，当前版本尚无法计算。可打开已有结果查看水位和流量。",
            Some("PLAN_NOT_FOUND") => "找不到所选方案，请检查工程目录中的方案文件",
            Some("ENGINE_OUTPUT_INVALID") => "结果数据不完整，请检查水位、流量和模拟时段",
            Some("ENGINE_START_FAILED") => "计算程序启动失败，请检查工作台安装目录",
            Some("ENGINE_TIMEOUT") => "计算超时，请检查模拟时长和计算步长",
            Some("ENGINE_OUTPUT_MISSING" | "ENGINE_SOLUTION_FAILED" | "ENGINE_FAILED") =>
                "计算未完成，请检查边界条件、断面和计算步长",
            _ => "无法完成计算，请检查方案引用的几何和水文文件是否齐全",
        };
        return Err(message.into());
    }
    // The sandbox may also contain older results from other plans.
    let path = response["data"]["result_hdf"].as_str().map(PathBuf::from)
        .ok_or("本次计算未生成结果文件")?;
    if !path.is_file() || !path.starts_with(sandbox) {
        return Err("找不到本次计算的结果文件".into());
    }
    Ok(path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identifies_the_boundary_when_a_hydrograph_is_invalid() {
        let output = br#"{"ok":false,"error":{"code":"INVALID_2D_HYDROGRAPH","details":{"boundary":"Upstream","stdout_tail":["FONT= BOLD"]}}}"#;
        let message = result_file(Path::new("."), false, output).unwrap_err();
        assert_eq!(message, "边界“Upstream”的过程线有误，请检查时间顺序和流量、水位是否缺失。");
    }

    #[test]
    fn reports_simulation_time_for_unconverged_sediment_run() {
        let output = br#"{"ok":false,"error":{"code":"ENGINE_SOLUTION_FAILED","details":{"simulation_seconds":38340,"stdout_tail":["FONT= BOLD"]}}}"#;
        assert_eq!(result_file(Path::new("."), false, output).unwrap_err(),
            "模拟开始后 10小时39分，水位未收敛，计算已停止。");
    }

    #[test]
    fn scales_direct_loads_and_named_sources_once() {
        let mut value = serde_json::json!({"reaches":[{
            "local_supply_tpy":[10,0,4],
            "local_sources":[{"loads":[3]}, {"loads_tpy":[1], "multiplier":4}]
        }]});
        scale_siam_json_supplies(&mut value, 0.5).unwrap();
        let reach = &value["reaches"][0];
        assert_eq!(reach["local_supply_tpy"], serde_json::json!([5.0,0.0,2.0]));
        assert_eq!(reach["local_sources"][0]["multiplier"], 0.5);
        assert_eq!(reach["local_sources"][1]["multiplier"], 2.0);
        assert_eq!(reach["local_sources"][1]["loads_tpy"][0], 1);
    }
}
