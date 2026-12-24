//! Workspace asset discovery and curated hydraulic engineering project catalog.

use std::path::{Path, PathBuf};

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub struct EngineStatus {
    pub name: &'static str,
    pub role: &'static str,
    pub path: Option<PathBuf>,
    pub size_kb: u64,
}

#[derive(Debug, Clone)]
pub struct CuratedExample {
    pub id: &'static str,
    pub title: &'static str,
    pub subtitle: &'static str,
    pub category: &'static str,
    pub rel_path: &'static str,
    pub plan_ext: Option<&'static str>,
    pub mode_hint: &'static str, // "2d" | "1d" | "dss" | "siam"
}

pub const CURATED_EXAMPLES: &[CuratedExample] = &[
    CuratedExample {
        id: "bald_eagle_2d",
        title: "Bald Eagle 溃坝洪水",
        subtitle: "查看各计算区的网格，模拟溃坝洪水过程",
        category: "二维流场",
        rel_path: r"examples\7.0.2 Examples\2D Unsteady Flow Hydraulics\BaldEagleCrkMulti2D\BaldEagleDamBrk.g09.hdf",
        plan_ext: Some("p03"),
        mode_hint: "2d",
    },
    CuratedExample {
        id: "weise_2d",
        title: "Weise 泥沙水槽",
        subtitle: "查看水槽网格与水深变化",
        category: "二维流场",
        rel_path: r"examples\7.0.2 Examples\2D Sediment Transport\Weise_2D\Weise.g08.hdf",
        plan_ext: Some("p01"),
        mode_hint: "2d",
    },
    CuratedExample {
        id: "muncie_2d",
        title: "Muncie 城区防洪网格",
        subtitle: "查看城区地形和计算网格",
        category: "二维网格",
        rel_path: r"examples\7.0.2 Examples\2D Unsteady Flow Hydraulics\Muncie\Muncie.g02.hdf",
        plan_ext: None,
        mode_hint: "2d",
    },
    CuratedExample {
        id: "ex1_steady",
        title: "Critical Creek 河网",
        subtitle: "比较不同流量下的水面线与横断面",
        category: "一维恒定流",
        rel_path: r"examples\7.0.2 Examples\1D Steady Flow Hydraulics\Chapter 4 Example Data\EX1.prj",
        plan_ext: Some("p01"),
        mode_hint: "1d",
    },
    CuratedExample {
        id: "diamond_1d",
        title: "Diamond 河道非恒定流",
        subtitle: "查看河道沿程水位和流量变化",
        category: "一维非恒定流",
        rel_path: r"examples\7.0.2 Examples\Applications Guide\Example 17 - Unsteady Flow Application\Diamond.prj",
        plan_ext: Some("p01"),
        mode_hint: "1d",
    },
    CuratedExample {
        id: "beaver_dss",
        title: "Beaver Creek 水文库",
        subtitle: "查找测站记录，查看水位和流量过程线",
        category: "DSS 数据",
        rel_path: r"examples\7.0.2 Examples\1D Unsteady Flow Hydraulics\Bridge Hydraulics\beaver.dss",
        plan_ext: None,
        mode_hint: "dss",
    },
    CuratedExample {
        id: "baldeagle_dss",
        title: "Bald Eagle 边界水文库",
        subtitle: "查看大坝入流和边界条件",
        category: "DSS 数据",
        rel_path: r"examples\7.0.2 Examples\2D Unsteady Flow Hydraulics\BaldEagleCrkMulti2D\BaldEagleDamBrk.dss",
        plan_ext: None,
        mode_hint: "dss",
    },
    CuratedExample {
        id: "hickahala_siam",
        title: "Hickahala 流域泥沙",
        subtitle: "调整来沙量，比较各河段的冲淤变化",
        category: "泥沙预算",
        rel_path: r"examples\7.0.2 Examples\1D Sediment Transport\SIAM Example\hick85.h01.SiamInput",
        plan_ext: None,
        mode_hint: "siam",
    },
];

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub struct WorkspaceEnv {
    pub repo_root: PathBuf,
    pub dist_x64: PathBuf,
    pub dist_bin64: PathBuf,
    pub hec_dss_dll: Option<PathBuf>,
    pub hdf5_dll: Option<PathBuf>,
    pub siam_exe: Option<PathBuf>,
    pub ras_cli_exe: Option<PathBuf>,
    pub python_exe: PathBuf,
    pub engines: Vec<EngineStatus>,
    pub cpu_cores: usize,
    pub sediment_examples: Vec<&'static str>,
}

impl WorkspaceEnv {
    pub fn discover() -> Self {
        let repo_root = find_repo_root();
        let dist_root = repo_root.join("dist_reconstructed").join("HEC-RAS").join("7.0.2");
        let dist_x64 = dist_root.join("x64");
        let dist_bin64 = dist_root.join("bin64");

        let hec_dss_dll = first_existing(&[
            dist_bin64.join("hec_dss_core.dll"),
            repo_root
                .join("reconstructed")
                .join("native_dlls")
                .join("hec_dss")
                .join("bin")
                .join("hec_dss_core.dll"),
        ]);

        let hdf5_dll = first_existing(&[
            dist_bin64.join("hdf5.dll"),
            dist_x64.join("hdf5.dll"),
        ]);

        let siam_exe = first_existing(&[
            repo_root
                .join("reconstructed")
                .join("tools")
                .join("siam")
                .join("bin")
                .join("SIAM_cli.exe"),
            dist_x64.join("SIAM_cli.exe"),
        ]);

        let ras_cli_exe = first_existing(&[
            repo_root
                .join("dist_reconstructed")
                .join("ras-cli")
                .join("ras-cli.exe"),
        ]);

        let python_exe = std::env::var_os("RIVER_PYTHON")
            .map(PathBuf::from).unwrap_or_else(|| PathBuf::from("python"));

        let engine_specs: &[(&str, &str)] = &[
            ("RasGeomPreprocess.exe", "几何与地形预处理"),
            ("RasUnsteady.exe", "一维/二维非恒定流与管网"),
        ];

        let engines = engine_specs
            .iter()
            .map(|(name, role)| {
                let p = dist_x64.join(name);
                if p.is_file() {
                    let size_kb = std::fs::metadata(&p).map(|m| m.len() / 1024).unwrap_or(0);
                    EngineStatus {
                        name,
                        role,
                        path: Some(p),
                        size_kb,
                    }
                } else {
                    EngineStatus {
                        name,
                        role,
                        path: None,
                        size_kb: 0,
                    }
                }
            })
            .collect();

        let cpu_cores = std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(4);

        // Inspect the plan once, outside the rendering loop. A geometry
        // file can be shared by hydraulic and sediment transport plans.
        let sediment_examples = CURATED_EXAMPLES.iter().filter(|ex| ex.mode_hint == "2d")
            .filter_map(|ex| {
                let plan = repo_root.join(ex.rel_path).with_extension("").with_extension(ex.plan_ext?);
                let bytes = std::fs::read(plan).ok()?;
                let text = String::from_utf8_lossy(&bytes);
                let enabled = text.lines().any(|line| line.strip_prefix("Run Sediment=")
                    .is_some_and(|value| matches!(value.trim(), "-1" | "1") || value.trim().eq_ignore_ascii_case("true")));
                enabled.then_some(ex.id)
            }).collect();

        Self {
            repo_root,
            sediment_examples,
            dist_x64,
            dist_bin64,
            hec_dss_dll,
            hdf5_dll,
            siam_exe,
            ras_cli_exe,
            python_exe,
            engines,
            cpu_cores,
        }
    }

    pub fn resolve_example(&self, ex: &CuratedExample) -> PathBuf {
        self.repo_root.join(ex.rel_path)
    }

    pub fn engines_ready_count(&self) -> usize {
        self.engines.iter().filter(|e| e.path.is_some()).count()
    }
}

fn first_existing(cands: &[PathBuf]) -> Option<PathBuf> {
    cands.iter().find(|p| p.is_file()).cloned()
}

pub fn find_repo_root() -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        for anc in exe.ancestors() {
            if anc.join("reconstructed").is_dir() && anc.join("build.py").is_file() {
                return anc.to_path_buf();
            }
        }
    }
    if let Ok(cwd) = std::env::current_dir() {
        for anc in cwd.ancestors() {
            if anc.join("reconstructed").is_dir() && anc.join("build.py").is_file() {
                return anc.to_path_buf();
            }
        }
        return cwd;
    }
    PathBuf::from(".")
}

/// Find official .dss, .hdf, .prj, or .SiamInput files inside a directory.
pub fn scan_project_files(dir: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Ok(rd) = std::fs::read_dir(dir) {
        for entry in rd.flatten() {
            let p = entry.path();
            if p.is_file() {
                let name = p
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("")
                    .to_ascii_lowercase();
                let result = name.strip_suffix(".hdf").and_then(|s| s.rsplit('.').next())
                    .is_some_and(|part| part.len() == 3 && part.starts_with(['g', 'p'])
                        && part.as_bytes()[1..].iter().all(u8::is_ascii_digit));
                if result
                    || name.ends_with(".dss")
                    || name.ends_with(".prj")
                    || name.ends_with(".siaminput")
                {
                    out.push(p);
                }
            }
        }
    }
    out.sort();
    out
}
