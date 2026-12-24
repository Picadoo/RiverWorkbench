//! Main RiverWorkbench Application Shell — Top-tier minimalist Rust/egui desktop workbench.

use crate::discovery::{
    scan_project_files, CuratedExample, WorkspaceEnv, CURATED_EXAMPLES,
};
use crate::ffi::dss::{export_record_csv, DssLibrary};
use crate::ffi::hdf5::{Hdf5Library, Profile1DData, Units, INCOMPLETE_RESULT, UNFINISHED_RESULT};
use crate::runner::{run_siam_native, spawn_sandbox_run, RunMode, RunOutcome};
use crate::theme::{self, Palette, ThemeMode};
use crate::views::{
    dss_explorer::{self, DssAction, DssExplorerState},
    flow_2d::{self, Flow2DState},
    overview::{self, OverviewAction},
    profile_1d::{self, Profile1DState},
    siam_budget::{self, SiamAction, SiamState},
};
use egui::{Color32, CornerRadius, Margin, RichText, Stroke, Vec2};
use std::path::{Path, PathBuf};
use std::sync::mpsc::Receiver;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ActiveTab {
    Overview,
    Flow2D,
    Profile1D,
    DssExplorer,
    SiamBudget,
}

impl ActiveTab {
    pub const ALL: [ActiveTab; 5] = [
        ActiveTab::Overview,
        ActiveTab::Flow2D,
        ActiveTab::Profile1D,
        ActiveTab::DssExplorer,
        ActiveTab::SiamBudget,
    ];

    pub fn label(self) -> &'static str {
        match self {
            ActiveTab::Overview => "项目",
            ActiveTab::Flow2D => "二维流场",
            ActiveTab::Profile1D => "一维剖面",
            ActiveTab::DssExplorer => "DSS 数据",
            ActiveTab::SiamBudget => "泥沙预算",
        }
    }
}

pub struct StartupConfig {
    pub open_path: Option<PathBuf>,
    pub initial_tab: ActiveTab,
    pub theme: ThemeMode,
    pub screenshot_out: Option<PathBuf>,
}

pub struct HecRasStudioApp {
    env: WorkspaceEnv,
    dss_lib: Option<DssLibrary>,
    hdf5_lib: Option<Hdf5Library>,

    theme_mode: ThemeMode,
    active_tab: ActiveTab,
    sidebar_open: bool,

    sibling_files: Vec<PathBuf>,

    flow2d: Flow2DState,
    profile1d: Profile1DState,
    control_note: Option<String>,
    dss: DssExplorerState,
    siam: SiamState,

    ras_threads: usize,
    job_rx: Option<Receiver<RunOutcome>>,
    status_toast: Option<(String, bool)>,
    last_frame_time: Option<f64>,
    screenshot_out: Option<PathBuf>,
    screenshot_frames: u32,
}

impl HecRasStudioApp {
    pub fn new(cc: &eframe::CreationContext<'_>, cfg: StartupConfig) -> Self {
        Self::with_context(&cc.egui_ctx, cfg)
    }

    fn with_context(ctx: &egui::Context, cfg: StartupConfig) -> Self {
        theme::configure_fonts(ctx);
        theme::apply_theme(ctx, cfg.theme);

        let env = WorkspaceEnv::discover();
        let dss_lib = env
            .hec_dss_dll
            .as_ref()
            .and_then(|p| DssLibrary::load(p).ok());

        let hdf5_lib = env
            .hdf5_dll
            .as_ref()
            .and_then(|p| Hdf5Library::load(p).ok());

        let default_threads = (env.cpu_cores / 2).clamp(1, 8);

        let mut app = Self {
            env,
            dss_lib,
            hdf5_lib,
            theme_mode: cfg.theme,
            active_tab: cfg.initial_tab,
            sidebar_open: false,
            sibling_files: Vec::new(),
            flow2d: Flow2DState::default(),
            profile1d: Profile1DState::default(),
            control_note: None,
            dss: DssExplorerState::default(),
            siam: SiamState::default(),
            ras_threads: default_threads,
            job_rx: None,
            status_toast: None,
            last_frame_time: None,
            screenshot_out: cfg.screenshot_out.clone(),
            screenshot_frames: 0,
        };

        if let Some(ref p) = cfg.open_path {
            app.open_any_file(p);
        }
        app
    }

    fn set_toast(&mut self, msg: impl Into<String>, is_err: bool) {
        self.status_toast = Some((msg.into(), is_err));
    }

    pub fn open_any_file(&mut self, path: &Path) {
        if !path.is_file() {
            self.set_toast("找不到文件，请检查文件位置", true);
            return;
        }
        let low = path.file_name().and_then(|s| s.to_str()).unwrap_or("").to_ascii_lowercase();
        if low.ends_with(".dss") {
            self.load_dss_file(path);
        } else if low.ends_with(".hdf") {
            self.load_hdf_file(path, None);
        } else if low.ends_with(".siaminput") || low.ends_with(".json") {
            self.load_siam_file(path, 1.0);
        } else if low.ends_with(".prj") {
            self.start_sandbox_run(path.to_path_buf(), None, RunMode::Plan);
        } else {
            self.set_toast("请选择工程、计算结果、水文数据或泥沙输入文件", true);
        }
    }

    fn remember_file(&mut self, path: &Path) {
        if let Some(dir) = path.parent() {
            if self.sibling_files.first().and_then(|f| f.parent()) != Some(dir) {
                self.sibling_files = scan_project_files(dir);
            }
        }
    }

    fn displayed_file(&self) -> Option<&Path> {
        match self.active_tab {
            ActiveTab::Flow2D => self.flow2d.mesh.as_ref().map(|m| Path::new(&m.file_path)),
            ActiveTab::Profile1D => self.profile1d.data.as_ref().map(|d| Path::new(&d.file_path)),
            ActiveTab::DssExplorer => self.dss.catalog.as_ref().map(|d| Path::new(&d.file_path)),
            ActiveTab::SiamBudget => self.siam.input_path.as_deref(),
            ActiveTab::Overview => None,
        }
    }

    fn load_hdf_file(&mut self, path: &Path, area: Option<&str>) {
        let Some(ref h5) = self.hdf5_lib else {
            self.set_toast("结果读取组件不可用，请检查安装目录", true);
            return;
        };
        match h5.load_ras_hdf(path, area) {
            Ok(bundle) => {
                self.remember_file(path);
                let profile = bundle.profile_1d.as_ref();
                self.control_note = control_note(
                    path,
                    bundle.mesh_2d.as_ref().filter(|mesh| mesh.n_frames > 0),
                    profile,
                ).or_else(|| bundle.mesh_2d.as_ref().filter(|mesh| mesh.has_moving_bed())
                    .map(|_| "二维泥沙精度尚待验证，请复核水位和冲淤量。".to_owned()))
                    .or_else(|| profile.filter(|data| data.has_moving_bed())
                    .map(|_| "请结合实测断面复核河床冲淤量。".to_owned()));
                if bundle.mesh_2d.is_none() {
                    self.flow2d = Flow2DState::default();
                }
                if bundle.profile_1d.is_none() {
                    self.profile1d = Profile1DState::default();
                }
                let mut switched = false;
                if let Some(m2d) = bundle.mesh_2d {
                    let info = if m2d.n_frames > 0 {
                        format!("{} 个网格 · {} 个时段", m2d.visible_cells, m2d.n_frames)
                    } else {
                        format!("{} 个网格", m2d.visible_cells)
                    };
                    self.flow2d.set_mesh(m2d);
                    self.active_tab = ActiveTab::Flow2D;
                    self.set_toast(info, false);
                    switched = true;
                }
                if let Some(p1d) = bundle.profile_1d {
                    let count_label = if p1d.is_unsteady { "个时段" } else { "条水面线" };
                    let info = format!("{} 个断面 · {} {count_label}", p1d.n_xs, p1d.n_profiles_or_frames);
                    self.profile1d.set_data(p1d);
                    if !switched {
                        self.active_tab = ActiveTab::Profile1D;
                        self.set_toast(info, false);
                    }
                }
            }
            Err(message) if message == INCOMPLETE_RESULT || message == UNFINISHED_RESULT => {
                self.active_tab = ActiveTab::Overview;
                self.set_toast(message, true);
            }
            Err(_) => self.set_toast("无法读取结果，请选择包含一维断面或二维网格的 HDF 文件", true),
        }
    }

    fn load_dss_file(&mut self, path: &Path) {
        let Some(ref dss_lib) = self.dss_lib else {
            self.set_toast("水文数据读取组件不可用，请检查安装目录", true);
            return;
        };
        match dss_lib.load_catalog(path) {
            Ok(cat) => {
                let msg = format!("已载入 {} 条水文记录", cat.entries.len());
                let first_plot = cat
                    .entries
                    .iter()
                    .position(|e| e.is_time_series() || e.is_paired_data());
                self.remember_file(path);
                self.dss.set_catalog(cat);
                self.active_tab = ActiveTab::DssExplorer;
                self.set_toast(msg, false);
                if let Some(idx) = first_plot {
                    self.select_dss_record(idx);
                }
            }
            Err(_) => self.set_toast("无法读取水文数据，请检查 DSS 文件是否完整", true),
        }
    }

    fn select_dss_record(&mut self, idx: usize) {
        let (Some(ref dss_lib), Some(ref cat)) = (&self.dss_lib, &self.dss.catalog) else {
            return;
        };
        let Some(entry) = cat.entries.get(idx) else {
            return;
        };
        let dss_path = PathBuf::from(&cat.file_path);
        match dss_lib.read_record(&dss_path, &entry.pathname, entry.record_type) {
            Ok(payload) => {
                self.dss.selected_entry_idx = Some(idx);
                self.dss.active_payload = Some(payload);
                self.dss.last_error = None;
            }
            Err(_) => {
                self.dss.selected_entry_idx = Some(idx);
                self.dss.active_payload = None;
                self.dss.last_error = Some("这条记录无法绘图，请选择时间序列或成对数据".into());
            }
        }
    }

    fn load_siam_file(&mut self, path: &Path, scale: f64) {
        self.remember_file(path);
        self.siam.input_path = Some(path.to_path_buf());
        self.siam.supply_scale = scale;
        match run_siam_native(&self.env, path, scale) {
            Ok(res) => {
                let msg = format!("泥沙收支计算完成 · {} 个河段", res.reaches.len());
                self.siam.result = Some(res);
                self.siam.last_error = None;
                self.active_tab = ActiveTab::SiamBudget;
                self.set_toast(msg, false);
            }
            Err(_) => {
                self.siam.result = None;
                self.siam.last_error = Some("请检查河段连接、来沙量及粒径分组，再重新计算".into());
                self.active_tab = ActiveTab::SiamBudget;
                self.set_toast("泥沙预算计算失败", true);
            }
        }
    }

    fn start_sandbox_run(&mut self, project_path: PathBuf, plan_ext: Option<String>, mode: RunMode) {
        if self.job_rx.is_some() {
            self.set_toast("已有计算任务正在运行", true);
            return;
        }
        self.remember_file(&project_path);
        self.control_note = None;
        self.flow2d = Flow2DState::default();
        self.profile1d = Profile1DState::default();
        self.job_rx = Some(spawn_sandbox_run(
            self.env.clone(),
            project_path,
            plan_ext,
            self.ras_threads,
            mode,
        ));
        let message = match mode {
            RunMode::Plan => "正在按工程方案计算",
            RunMode::HydraulicsOnly => "正在计算水位和流量",
            RunMode::Coupled => "正在计算水位、流量和河床冲淤量",
        };
        self.set_toast(message, false);
    }

    fn run_curated_sandbox(&mut self, ex: &CuratedExample, mode: RunMode) {
        let path = self.env.resolve_example(ex);
        // Match the geometry to its own project even when a folder contains several projects.
        let prj = if ex.mode_hint == "2d" {
            path.with_extension("").with_extension("prj")
        } else {
            path
        };
        if prj.is_file() {
            self.start_sandbox_run(prj, ex.plan_ext.map(str::to_owned), mode);
        } else {
            self.set_toast("找不到对应的工程文件，请检查示例目录", true);
        }
    }

    fn poll_background_job(&mut self) {
        let Some(rx) = &self.job_rx else { return };
        let result = match rx.try_recv() {
            Ok(result) => result,
            Err(std::sync::mpsc::TryRecvError::Empty) => return,
            Err(std::sync::mpsc::TryRecvError::Disconnected) => Err("计算已中断，请重新运行".into()),
        };
        self.job_rx = None;
        match result {
            Ok(path) => self.load_hdf_file(&path, None),
            Err(message) => self.set_toast(message, true),
        }
    }

    fn open_file_dialog(&mut self, filters: &[(&str, &[&str])]) {
        let mut dlg = rfd::FileDialog::new();
        for (name, exts) in filters {
            dlg = dlg.add_filter(*name, exts);
        }
        let ex_dir = self.env.repo_root.join("examples").join("7.0.2 Examples");
        if ex_dir.is_dir() {
            dlg = dlg.set_directory(ex_dir);
        }
        if let Some(path) = dlg.pick_file() {
            self.open_any_file(&path);
        }
    }
}

impl eframe::App for HecRasStudioApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.render(ctx);
    }
}

impl HecRasStudioApp {
    fn render(&mut self, ctx: &egui::Context) {
        let p = theme::apply_theme(ctx, self.theme_mode);

        // Advance only the visible time series.
        let now = ctx.input(|i| i.time);
        let dt = self
            .last_frame_time
            .map(|prev| (now - prev).clamp(0.0, 0.1))
            .unwrap_or(0.016);
        self.last_frame_time = Some(now);
        self.poll_background_job();
        let animating = match self.active_tab {
            ActiveTab::Flow2D => self.flow2d.tick_playback(dt),
            ActiveTab::Profile1D => self.profile1d.tick_playback(dt),
            _ => false,
        };
        if animating || self.screenshot_out.is_some() {
            ctx.request_repaint();
        } else if self.job_rx.is_some() {
            ctx.request_repaint_after(std::time::Duration::from_millis(100));
        }

        // Handle built-in GPU framebuffer screenshot capture (`--screenshot <out.png>`)
        if let Some(ref out_png) = self.screenshot_out.clone() {
            let mut captured: Option<std::sync::Arc<egui::ColorImage>> = None;
            ctx.input(|i| {
                for ev in &i.events {
                    if let egui::Event::Screenshot { image, .. } = ev {
                        captured = Some(image.clone());
                    }
                }
            });
            if let Some(img) = captured {
                if let Ok(file) = std::fs::File::create(out_png) {
                    let w = std::io::BufWriter::new(file);
                    let mut enc = png::Encoder::new(w, img.size[0] as u32, img.size[1] as u32);
                    enc.set_color(png::ColorType::Rgba);
                    enc.set_depth(png::BitDepth::Eight);
                    if let Ok(mut writer) = enc.write_header() {
                        let bytes: Vec<u8> = img
                            .pixels
                            .iter()
                            .flat_map(|c| c.to_array())
                            .collect();
                        let _ = writer.write_image_data(&bytes);
                    }
                }
                self.screenshot_out = None;
                ctx.send_viewport_cmd(egui::ViewportCommand::Close);
            } else {
                self.screenshot_frames += 1;
                if self.screenshot_frames == 4 {
                    ctx.send_viewport_cmd(egui::ViewportCommand::Screenshot(Default::default()));
                }
            }
        }

        let previous_tab = self.active_tab;
        // Keyboard shortcuts (when not typing in a text field)
        if !ctx.wants_keyboard_input() {
            ctx.input(|i| {
                if i.key_pressed(egui::Key::Num1) {
                    self.active_tab = ActiveTab::Overview;
                } else if i.key_pressed(egui::Key::Num2) {
                    self.active_tab = ActiveTab::Flow2D;
                } else if i.key_pressed(egui::Key::Num3) {
                    self.active_tab = ActiveTab::Profile1D;
                } else if i.key_pressed(egui::Key::Num4) {
                    self.active_tab = ActiveTab::DssExplorer;
                } else if i.key_pressed(egui::Key::Num5) {
                    self.active_tab = ActiveTab::SiamBudget;
                } else if i.key_pressed(egui::Key::Space) {
                    match self.active_tab {
                        ActiveTab::Flow2D => self.flow2d.playing = !self.flow2d.playing,
                        ActiveTab::Profile1D => self.profile1d.playing = !self.profile1d.playing,
                        _ => {}
                    }
                }
            });
        }

        // --- TOP HEADER BAR (48px minimalist glass bar) ---
        egui::TopBottomPanel::top("studio_header")
            .exact_height(48.0)
            .frame(
                egui::Frame::new()
                    .fill(p.header_bg)
                    .stroke(Stroke::new(1.0, p.border_subtle))
                    .inner_margin(Margin::symmetric(14, 0)),
            )
            .show(ctx, |ui| {
                ui.horizontal_centered(|ui| {
                    // Sidebar toggle
                    if ui
                        .add(
                            egui::Button::new(RichText::new("工程列表").size(13.0).color(p.text_secondary))
                                .fill(Color32::TRANSPARENT)
                                .stroke(Stroke::NONE),
                        )
                        .on_hover_text("显示或隐藏示例与工程文件")
                        .clicked()
                    {
                        self.sidebar_open = !self.sidebar_open;
                    }

                    // Minimalist custom wave brand mark
                    let (logo_rect, _) =
                        ui.allocate_exact_size(Vec2::new(22.0, 22.0), egui::Sense::hover());
                    paint_wave_emblem(ui.painter(), logo_rect, p.accent);

                    ui.label(
                        RichText::new("河流工作台")
                            .size(15.0)
                            .strong()
                            .color(p.text_primary),
                    );
                    ui.add_space(14.0);

                    // Segmented navigation pills
                    egui::Frame::new()
                        .fill(p.input_bg)
                        .stroke(Stroke::new(1.0, p.border_subtle))
                        .corner_radius(CornerRadius::same(9))
                        .inner_margin(Margin::symmetric(4, 3))
                        .show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.spacing_mut().item_spacing.x = 3.0;
                                for tab in ActiveTab::ALL {
                                    if (tab == ActiveTab::DssExplorer && self.env.hec_dss_dll.is_none())
                                        || (tab == ActiveTab::SiamBudget && self.env.siam_exe.is_none()) {
                                        continue;
                                    }
                                    let active = self.active_tab == tab;
                                    let btn = egui::Button::new(
                                        RichText::new(tab.label())
                                            .size(12.5)
                                            .strong()
                                            .color(if active {
                                                p.accent
                                            } else {
                                                p.text_secondary
                                            }),
                                    )
                                    .fill(if active {
                                        p.accent_soft
                                    } else {
                                        Color32::TRANSPARENT
                                    })
                                    .stroke(if active {
                                        Stroke::new(1.0, p.accent)
                                    } else {
                                        Stroke::NONE
                                    })
                                    .corner_radius(CornerRadius::same(6));
                                    if ui.add(btn).clicked() {
                                        self.active_tab = tab;
                                    }
                                }
                            });
                        });

                    // Right action cluster
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        // Theme toggle
                        let theme_lbl = match self.theme_mode {
                            ThemeMode::Dark => "浅色",
                            ThemeMode::Light => "深色",
                        };
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new(theme_lbl).size(12.0).color(p.text_secondary),
                                )
                                .corner_radius(CornerRadius::same(7)),
                            )
                            .clicked()
                        {
                            self.theme_mode = match self.theme_mode {
                                ThemeMode::Dark => ThemeMode::Light,
                                ThemeMode::Light => ThemeMode::Dark,
                            };
                        }

                        // Open file button
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("打开").size(12.5).color(p.accent),
                                )
                                .fill(p.accent_soft)
                                .stroke(Stroke::new(1.0, p.accent))
                                .corner_radius(CornerRadius::same(7)),
                            )
                            .clicked()
                        {
                            self.open_file_dialog(&[
                                ("工程和水文数据", &["hdf", "dss", "prj", "SiamInput", "json"]),
                                ("所有文件", &["*"]),
                            ]);
                        }

                        if self.job_rx.is_some() {
                            ui.spinner();
                            ui.label("计算中");
                        }
                        ui.menu_button("计算设置", |ui| {
                            ui.label("并行计算线程数");
                            let limit = self.env.cpu_cores.min(16);
                            let mut options = vec![1, 2, 4, 8, self.ras_threads, limit];
                            options.sort_unstable();
                            options.dedup();
                            for t in options.into_iter().filter(|&t| t <= limit) {
                                if ui.selectable_value(&mut self.ras_threads, t, format!("{t} 线程")).clicked() {
                                    ui.close_menu();
                                }
                            }
                        });

                    });
                });
            });

        if self.active_tab != previous_tab {
            self.status_toast = None;
        }
        // --- BOTTOM SLIM STATUS BAR (26px) ---
        egui::TopBottomPanel::bottom("studio_status_bar")
            .exact_height(26.0)
            .frame(
                egui::Frame::new()
                    .fill(p.header_bg)
                    .stroke(Stroke::new(1.0, p.border_subtle))
                    .inner_margin(Margin::symmetric(14, 0)),
            )
            .show(ctx, |ui| {
                ui.horizontal_centered(|ui| {
                    if let Some((ref msg, is_err)) = self.status_toast {
                        ui.label(
                            RichText::new(msg)
                                .size(11.5)
                                .color(if is_err { p.danger } else { p.text_secondary }),
                        );
                    } else {
                        ui.label(
                            RichText::new("就绪")
                                .size(11.5)
                                .color(p.text_muted),
                        );
                    }

                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if let Some(f) = self.displayed_file() {
                            let name = f.file_name().and_then(|s| s.to_str()).unwrap_or("");
                            let label = RichText::new(project_file_label(f)).size(11.5).color(p.text_secondary);
                            let width = ui.available_width().min(300.0);
                            ui.add_sized([width, 20.0], egui::Label::new(label).truncate()).on_hover_text(name);
                        }
                    });
                });
            });

        if matches!(self.active_tab, ActiveTab::Profile1D | ActiveTab::Flow2D) {
            let mesh = self.flow2d.mesh.as_ref().filter(|_| self.active_tab == ActiveTab::Flow2D);
            let swing = mesh.and_then(|mesh| Some((mesh.stage_swing?, mesh.units.length())));
            let sediment_warning = mesh.and_then(|mesh| mesh.sediment_warning.as_deref());
            if swing.is_some() || sediment_warning.is_some() {
                let mut inspect = false;
                egui::TopBottomPanel::top("stage_swing_notice")
                    .frame(egui::Frame::new().fill(p.warning_soft).inner_margin(Margin::symmetric(14, 6)))
                    .show(ctx, |ui| {
                        if let Some(note) = sediment_warning {
                            ui.colored_label(p.warning, note);
                        }
                        if let Some((peak, unit)) = swing {
                            ui.horizontal_wrapped(|ui| {
                                ui.colored_label(p.warning, format!(
                                    "网格 {} 水位反复涨落，相邻时段最大变化 {:.2} {unit}。请复核计算步长。",
                                    peak.cell + 1, peak.change
                                ));
                                inspect = ui.button("查看过程线").clicked();
                            });
                        }
                    });
                if inspect {
                    self.flow2d.inspect_swing();
                }
            } else if let Some(note) = self.control_note.as_deref() {
                egui::TopBottomPanel::top("control_notice")
                    .frame(egui::Frame::new().fill(p.warning_soft).inner_margin(Margin::symmetric(14, 6)))
                    .show(ctx, |ui| { ui.colored_label(p.warning, note); });
            }
        }

        // --- COLLAPSIBLE LEFT WORKSPACE RAIL (236px) ---
        if self.sidebar_open {
            egui::SidePanel::left("studio_left_rail")
                .resizable(true)
                .default_width(236.0)
                .min_width(190.0)
                .max_width(320.0)
                .frame(
                    egui::Frame::new()
                        .fill(p.sidebar_bg)
                        .stroke(Stroke::new(1.0, p.border_subtle))
                        .inner_margin(Margin::same(12)),
                )
                .show(ctx, |ui| {
                    self.render_left_rail(ui, &p);
                });
        }

        // --- CENTRAL WORKSPACE ---
        let center_margin = if self.active_tab == ActiveTab::Flow2D
            || self.active_tab == ActiveTab::DssExplorer
        {
            Margin::ZERO
        } else {
            Margin::same(14)
        };
        egui::CentralPanel::default()
            .frame(egui::Frame::new().fill(p.canvas_bg).inner_margin(center_margin))
            .show(ctx, |ui| match self.active_tab {
                ActiveTab::Overview => {
                    if let Some(act) = overview::render(
                        ui,
                        &p,
                        &self.env,
                        self.job_rx.is_some(),
                    ) {
                        match act {
                            OverviewAction::OpenExample(ex) => {
                                let path = self.env.resolve_example(ex);
                                self.open_any_file(&path);
                            }
                            OverviewAction::RunExampleSandbox(ex, mode) => {
                                self.run_curated_sandbox(ex, mode);
                            }
                            OverviewAction::OpenFileDialog => {
                                self.open_file_dialog(&[
                                    ("工程和水文数据", &["hdf", "dss", "prj", "SiamInput", "json"]),
                                    ("所有文件", &["*"]),
                                ]);
                            }
                        }
                    }
                }
                ActiveTab::Flow2D => {
                    if let Some(new_area) =
                        flow_2d::render(ui, &p, self.theme_mode, &mut self.flow2d)
                    {
                        if let Some(path_str) =
                            self.flow2d.mesh.as_ref().map(|m| m.file_path.clone())
                        {
                            self.load_hdf_file(Path::new(&path_str), Some(&new_area));
                        }
                    }
                }
                ActiveTab::Profile1D => {
                    profile_1d::render(ui, &p, &mut self.profile1d);
                }
                ActiveTab::DssExplorer => {
                    if let Some(act) = dss_explorer::render(ui, &p, &mut self.dss) {
                        match act {
                            DssAction::SelectRecord(idx) => self.select_dss_record(idx),
                            DssAction::OpenDssDialog => {
                                self.open_file_dialog(&[("水文数据", &["dss"])]);
                            }
                            DssAction::ExportCsv => {
                                if let Some(ref payload) = self.dss.active_payload {
                                    if let Some(save_path) = rfd::FileDialog::new()
                                        .add_filter("CSV", &["csv"])
                                        .set_file_name("dss_export.csv")
                                        .save_file()
                                    {
                                        match export_record_csv(payload, &save_path) {
                                            Ok(()) => self.set_toast(
                                                "已导出 CSV 文件",
                                                false,
                                            ),
                                            Err(_) => self.set_toast("导出失败，请检查文件是否正在使用", true),
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                ActiveTab::SiamBudget => {
                    if let Some(act) = siam_budget::render(ui, &p, &mut self.siam) {
                        match act {
                            SiamAction::RunHickahalaDemo => {
                                if let Some(ex) =
                                    CURATED_EXAMPLES.iter().find(|e| e.id == "hickahala_siam")
                                {
                                    let path = self.env.resolve_example(ex);
                                    self.load_siam_file(&path, 1.0);
                                }
                            }
                            SiamAction::OpenSiamDialog => {
                                self.open_file_dialog(&[
                                    ("泥沙输入文件", &["SiamInput", "json"]),
                                    ("所有文件", &["*"]),
                                ]);
                            }
                            SiamAction::RerunWithScale(sc) => {
                                if let Some(inp) = self.siam.input_path.clone() {
                                    self.load_siam_file(&inp, sc);
                                }
                            }
                        }
                    }
                }
            });
    }
}

impl HecRasStudioApp {
    fn render_left_rail(&mut self, ui: &mut egui::Ui, p: &Palette) {
        egui::ScrollArea::vertical()
            .auto_shrink([false, false])
            .show(ui, |ui| {
                ui.label(
                    RichText::new("工程浏览")
                        .size(11.5)
                        .strong()
                        .color(p.text_muted),
                );
                ui.add_space(4.0);

                let mut clicked_ex: Option<&'static CuratedExample> = None;
                for ex in CURATED_EXAMPLES {
                    let path = self.env.resolve_example(ex);
                    if !path.is_file() { continue; }
                    let is_active = self.displayed_file() == Some(path.as_path());
                    let resp = ui.selectable_label(
                        is_active,
                        RichText::new(ex.title).size(12.5).color(if is_active {
                            p.accent
                        } else {
                            p.text_primary
                        }),
                    );
                    if resp.on_hover_text(ex.subtitle).clicked() {
                        clicked_ex = Some(ex);
                    }
                }
                if let Some(ex) = clicked_ex {
                    if ex.mode_hint == "1d" {
                        self.run_curated_sandbox(ex, RunMode::Plan);
                    } else {
                        let path = self.env.resolve_example(ex);
                        self.open_any_file(&path);
                    }
                }

                if !self.sibling_files.is_empty() {
                    ui.add_space(12.0);
                    ui.separator();
                    ui.add_space(6.0);
                    ui.label(
                        RichText::new("工程文件")
                            .size(11.5)
                            .strong()
                            .color(p.text_muted),
                    );
                    ui.add_space(4.0);

                    let mut open_sib: Option<PathBuf> = None;
                    for f in &self.sibling_files {
                        let name = project_file_label(f);
                        let is_act = self.displayed_file() == Some(f.as_path());
                        if ui
                            .selectable_label(
                                is_act,
                                RichText::new(name).size(12.0).color(if is_act {
                                    p.accent
                                } else {
                                    p.text_secondary
                                }),
                            )
                            .on_hover_text(f.file_name().unwrap_or_default().to_string_lossy())
                            .clicked()
                        {
                            open_sib = Some(f.clone());
                        }
                    }
                    if let Some(p_open) = open_sib {
                        self.open_any_file(&p_open);
                    }
                }
            });
    }
}

/// Minimalist geometric hydro-wave emblem drawn directly with crisp vector strokes.
fn paint_wave_emblem(painter: &egui::Painter, rect: egui::Rect, accent: Color32) {
    painter.rect_filled(
        rect,
        CornerRadius::same(6),
        Color32::from_rgba_unmultiplied(accent.r(), accent.g(), accent.b(), 30),
    );
    painter.rect_stroke(
        rect,
        CornerRadius::same(6),
        Stroke::new(1.0, accent),
        egui::StrokeKind::Inside,
    );
    let y1 = rect.center().y - 2.5;
    let y2 = rect.center().y + 3.0;
    let pts1 = vec![
        egui::pos2(rect.left() + 4.0, y1 + 1.5),
        egui::pos2(rect.left() + 8.5, y1 - 2.0),
        egui::pos2(rect.left() + 13.5, y1 + 2.0),
        egui::pos2(rect.right() - 4.0, y1 - 1.5),
    ];
    let pts2 = vec![
        egui::pos2(rect.left() + 4.0, y2 + 1.2),
        egui::pos2(rect.left() + 8.5, y2 - 1.8),
        egui::pos2(rect.left() + 13.5, y2 + 1.8),
        egui::pos2(rect.right() - 4.0, y2 - 1.2),
    ];
    painter.add(egui::Shape::line(pts1, Stroke::new(1.8, accent)));
    painter.add(egui::Shape::line(
        pts2,
        Stroke::new(1.4, accent.linear_multiply(0.65)),
    ));
}

fn project_file_label(file: &Path) -> String {
    let stem = file.file_stem().unwrap_or_default().to_string_lossy();
    let extension = file.extension().unwrap_or_default().to_string_lossy().to_ascii_lowercase();
    match extension.as_str() {
        "prj" => format!("{stem} · 工程"),
        "dss" => format!("{stem} · 水文数据"),
        "siaminput" | "json" => {
            let name = stem.rsplit_once('.').filter(|(_, id)| {
                id.len() == 3 && id.starts_with(['h', 'H']) && id[1..].bytes().all(|b| b.is_ascii_digit())
            }).map_or(stem.as_ref(), |(name, _)| name);
            format!("{name} · 泥沙输入")
        }
        "hdf" => {
            let stem = stem.strip_suffix(".tmp").unwrap_or(&stem);
            if let Some((name, id)) = stem.rsplit_once('.') {
                if id.len() == 3 && id.as_bytes()[1..].iter().all(u8::is_ascii_digit) {
                    let number = &id[1..];
                    match id.as_bytes()[0].to_ascii_lowercase() {
                        b'p' => return format!("{name} · 方案 {number} 结果"),
                        b'g' => return format!("{name} · 几何数据 {number}"),
                        _ => {}
                    }
                }
            }
            stem.to_owned()
        }
        _ => stem.into_owned(),
    }
}

// Read the selected plan's flow reference, including cases where its number differs from the plan.
fn control_note(
    path: &Path,
    mesh: Option<&crate::ffi::hdf5::Mesh2DData>,
    profile: Option<&Profile1DData>,
) -> Option<String> {
    let mut plan = path.with_extension("");
    if plan.extension()?.eq_ignore_ascii_case("tmp") { plan = plan.with_extension(""); }
    if !plan.extension()?.to_str()?.to_ascii_lowercase().starts_with('p') { return None; }
    let bytes = std::fs::read(&plan).ok()?;
    let text = String::from_utf8_lossy(&bytes);
    let tolerance = text.lines().find_map(|line| line.strip_prefix("UNET ZTol=")?.trim().parse::<f32>().ok());
    if let (Some(peak), Some(limit)) = (profile.and_then(|p| p.iteration_peak), tolerance) {
        if limit > 0.0 && peak.error >= limit {
            let when = peak.elapsed_seconds.map(crate::ffi::elapsed_label)
                .unwrap_or_else(|| format!("第 {} 个计算步", peak.step));
            let units = match profile.map(|p| p.units) {
                Some(Units::Us) => " ft",
                Some(Units::Metric) => " m",
                _ => "",
            };
            let relation = if peak.error > limit { "超过" } else { "达到" };
            let error = if peak.error - limit >= 0.0001 {
                format!("{:.4}", peak.error)
            } else {
                peak.error.to_string()
            };
            return Some(format!("{when}，水位迭代误差最大，为 {error}{units}，{relation}方案容差 {limit}{units}。"));
        }
    }
    let flow = text.lines().find_map(|line| line.strip_prefix("Flow File="))?.trim();
    if !flow.starts_with(['u', 'U']) || !flow[1..].bytes().all(|c| c.is_ascii_digit()) { return None; }
    let source = std::fs::read(plan.with_extension(flow)).unwrap_or_default();
    let input = String::from_utf8_lossy(&source);
    let note = if input.lines().any(|line| line.starts_with("Observed Stage and Flow Hydrograph=")) {
        Some("请用河道内的实测水位和流量核对沿程计算结果。")
    } else if input.lines().any(|line| line.starts_with("Navigation Dam=")) {
        Some("请按航运坝调度记录核对调闸时刻、坝前水位和过闸流量。")
    } else if input.lines().any(|line| line.starts_with("Rule Operation=") && line.contains("Sim Function=Sediment Concentration")) {
        Some("含沙量调闸结果待核验，请核对启闭时刻、分流量和蓄水区水位。")
    } else if input.lines().any(|line| line.starts_with("Rule Operation=")) {
        Some("请对照调度规则复核泵站启停、闸门开度和流量。")
    } else if mesh.is_some_and(|m| m.gates.is_empty()) && input.lines().any(|line| line.starts_with("Gate Openings="))
        && input.lines().any(|line| line.starts_with("Boundary Location=") && line.split(',').nth(4).is_some_and(|a| !a.trim().is_empty())) {
        Some("当前计算区缺少闸门过程线，无法查看过闸流量。")
    } else { None };
    note.map(str::to_owned)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn check_labels(shape: &egui::Shape, clip: egui::Rect) {
        match shape {
            egui::Shape::Vec(children) => {
                for child in children {
                    check_labels(child, clip);
                }
            }
            egui::Shape::Text(text) => {
                let label = text.galley.text();
                for token in ["�", "NaN", ".dll", ".exe", "[stderr]", "Some(", "reconstructed", "Traceback"] {
                    assert!(!label.contains(token), "Unexpected label {label:?}");
                }
                let bounds = text.visual_bounding_rect();
                if clip.intersects(bounds) && text.angle == 0.0 && label.chars().any(|c| ('一'..='鿿').contains(&c)) {
                    assert!(bounds.right() <= clip.right() + 2.0 && bounds.left() >= clip.left() - 2.0,
                        "Clipped label {label:?} at {bounds:?} in {clip:?}");
                }
            }
            _ => {}
        }
    }

    #[test]
    fn workbench_labels_fit_both_themes() {
        for theme in [ThemeMode::Light, ThemeMode::Dark] {
            let ctx = egui::Context::default();
            let mut app = HecRasStudioApp::with_context(&ctx, StartupConfig {
                open_path: None, initial_tab: ActiveTab::Overview, theme, screenshot_out: None,
            });
            for tab in ActiveTab::ALL {
                app.active_tab = tab;
                for size in [egui::vec2(1024.0, 680.0), egui::vec2(1440.0, 900.0)] {
                    let input = egui::RawInput {
                        screen_rect: Some(egui::Rect::from_min_size(egui::Pos2::ZERO, size)),
                        ..Default::default()
                    };
                    // Floating panels need one layout pass to determine their dimensions.
                    let _ = ctx.run(input.clone(), |ctx| app.render(ctx));
                    let output = ctx.run(input, |ctx| app.render(ctx));
                    for shape in output.shapes {
                        check_labels(&shape.shape, shape.clip_rect);
                    }
                }
            }
        }
    }
}
