#![cfg_attr(windows, windows_subsystem = "windows")]

//! RiverWorkbench Native Studio — Minimalist GPU-accelerated Rust + egui desktop showcase.
//!
//! Usage:
//!   river-workbench.exe
//!   river-workbench.exe --open <file.hdf|.dss|.prj|.SiamInput> [--theme dark|light]
//!   river-workbench.exe --self-test

mod app;
mod discovery;
mod ffi;
mod runner;
mod theme;
mod views;

use app::{ActiveTab, HecRasStudioApp, StartupConfig};
use discovery::WorkspaceEnv;
use std::path::PathBuf;
use theme::ThemeMode;

fn main() -> eframe::Result<()> {
    let args: Vec<String> = std::env::args().collect();

    if args.iter().any(|a| a == "--version") {
        println!("RiverWorkbench 0.1.0 (Rust + egui native GPU workbench)");
        return Ok(());
    }

    if args.iter().any(|a| a == "--self-test") {
        let sample = args.windows(2).find(|a| a[0] == "--open").map(|a| PathBuf::from(&a[1]));
        match run_headless_self_test(sample) {
            Ok(()) => std::process::exit(0),
            Err(e) => {
                eprintln!("[FAIL] {e}");
                std::process::exit(1);
            }
        }
    }

    let mut cfg = StartupConfig {
        open_path: None,
        initial_tab: ActiveTab::Overview,
        theme: ThemeMode::Dark,
        screenshot_out: None,
    };

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--open" if i + 1 < args.len() => {
                cfg.open_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--screenshot" if i + 1 < args.len() => {
                cfg.screenshot_out = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--theme" if i + 1 < args.len() => {
                cfg.theme = if args[i + 1].eq_ignore_ascii_case("light") {
                    ThemeMode::Light
                } else {
                    ThemeMode::Dark
                };
                i += 2;
            }
            "--tab" if i + 1 < args.len() => {
                cfg.initial_tab = match args[i + 1].to_ascii_lowercase().as_str() {
                    "2d" => ActiveTab::Flow2D,
                    "1d" => ActiveTab::Profile1D,
                    "dss" => ActiveTab::DssExplorer,
                    "siam" => ActiveTab::SiamBudget,
                    _ => ActiveTab::Overview,
                };
                i += 2;
            }
            other if !other.starts_with('-') && cfg.open_path.is_none() => {
                cfg.open_path = Some(PathBuf::from(other));
                i += 1;
            }
            _ => {
                i += 1;
            }
        }
    }

    let native_options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title("RiverWorkbench")
            .with_inner_size([1440.0, 900.0])
            .with_min_inner_size([1024.0, 680.0]),
        ..Default::default()
    };

    eframe::run_native(
        "RiverWorkbench",
        native_options,
        Box::new(move |cc| Ok(Box::new(HecRasStudioApp::new(cc, cfg)))),
    )
}

fn run_headless_self_test(sample: Option<PathBuf>) -> Result<(), String> {
    let env = WorkspaceEnv::discover();
    if env.engines_ready_count() != env.engines.len() {
        return Err("Build the geometry and unsteady flow engines first.".into());
    }
    if let Some(file) = sample {
        if file.extension().is_some_and(|s| s.eq_ignore_ascii_case("dss")) {
            let path = env.hec_dss_dll.as_deref().ok_or("DSS runtime missing")?;
            let lib = ffi::dss::DssLibrary::load(path)?;
            let catalog = lib.load_catalog(&file)?;
            println!("DSS {} read {} records in {:.2} ms", lib.version_string(),
                catalog.entries.len(), catalog.load_ms);
        } else {
            let path = env.hdf5_dll.as_deref().ok_or("HDF5 runtime missing")?;
            let lib = ffi::hdf5::Hdf5Library::load(path)?;
            let result = lib.load_ras_hdf(&file, None)?;
            if let Some(mesh) = result.mesh_2d {
                println!("HDF5 {} read {} cells in {:.2} ms", lib.version(), mesh.n_cells, mesh.load_ms);
            } else if let Some(profile) = result.profile_1d {
                println!("HDF5 {} read {} sections in {:.2} ms", lib.version(), profile.n_xs, profile.load_ms);
            } else {
                return Err("No cross sections or mesh found.".into());
            }
        }
    }
    for cm in theme::Colormap::ALL {
        let c0 = cm.sample(0.0);
        let c1 = cm.sample(1.0);
        if c0 == c1 {
            return Err(format!("Degenerate colormap {:?}", cm));
        }
    }
    println!("RiverWorkbench engines and colormaps OK");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_colormaps_monotonic_distinct() {
        for cm in theme::Colormap::ALL {
            let a = cm.sample(0.0);
            let b = cm.sample(0.5);
            let c = cm.sample(1.0);
            assert_ne!(a, c);
            assert_ne!(a, b);
        }
    }

    #[test]
    #[ignore = "Requires a local build of both native engines"]
    fn local_engines_and_colors() {
        run_headless_self_test(None).expect("headless self-test must pass");
    }
}
