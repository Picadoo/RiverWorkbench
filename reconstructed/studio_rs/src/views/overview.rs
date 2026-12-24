//! Project launcher.
use crate::discovery::{CuratedExample, WorkspaceEnv, CURATED_EXAMPLES};
use crate::runner::RunMode;
use crate::theme::{self, Palette};
use egui::{Button, CornerRadius, RichText, Sense, Stroke, Ui, Vec2};

pub enum OverviewAction {
    OpenExample(&'static CuratedExample),
    RunExampleSandbox(&'static CuratedExample, RunMode),
    OpenFileDialog,
}

pub fn render(ui: &mut Ui, p: &Palette, env: &WorkspaceEnv, running: bool) -> Option<OverviewAction> {
    let mut action = None;
    egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
        let header = theme::card_frame(p).show(ui, |ui| {
            ui.set_min_width(ui.available_width());
            ui.label(RichText::new("河道与洪泛区分析").size(24.0).strong().color(p.text_primary));
            ui.add_space(8.0);
            ui.horizontal_wrapped(|ui| {
                if ui.add(Button::new(RichText::new("打开工程或数据").strong().color(p.canvas_bg))
                    .min_size(Vec2::new(138.0, 32.0)).fill(p.accent).stroke(Stroke::NONE)
                    .corner_radius(CornerRadius::same(7))).clicked() {
                    action = Some(OverviewAction::OpenFileDialog);
                }
                ui.label(RichText::new("可打开非恒定流工程或查看已有计算结果").size(13.0).color(p.text_secondary));
            });
        });
        if ui.available_width() > 760.0 {
            let mut art = header.response.rect;
            art.min.x = art.center().x;
            theme::paint_hero_contours(ui.painter(), art, p);
        }
        ui.add_space(14.0);
        let examples: Vec<_> = CURATED_EXAMPLES.iter()
            .filter(|ex| env.resolve_example(ex).is_file()).collect();
        if examples.is_empty() {
            theme::card_frame(p).show(ui, |ui| {
                ui.label(RichText::new("开始分析").strong().size(17.0).color(p.text_primary));
                ui.add_space(8.0);
                ui.label("打开工程文件（.prj）后，程序会在独立目录中计算当前方案。");
                ui.label("打开结果文件（.hdf）可直接查看水位、流量和水深随时间的变化。");
                if env.hdf5_dll.is_none() {
                    ui.colored_label(p.warning, "尚未配置 HDF5 读取库，请按安装说明完成配置。");
                }
            });
        } else {
            ui.label(RichText::new("示例工程").size(17.0).strong().color(p.text_primary));
        }
        let columns = if ui.available_width() >= 860.0 { 2 } else { 1 };
        for row in examples.chunks(columns) {
            ui.columns(columns, |cols| {
                for (column, ex) in cols.iter_mut().zip(row) {
                    let available = env.resolve_example(ex).is_file();
                    theme::card_frame(p).show(column, |ui| {
                        ui.set_min_width(ui.available_width());
                        ui.horizontal(|ui| {
                            let (rect, _) = ui.allocate_exact_size(Vec2::new(62.0, 54.0), Sense::hover());
                            theme::paint_module_thumbnail(ui.painter(), rect, ex.mode_hint, p);
                            ui.add_space(6.0);
                            ui.vertical(|ui| {
                                ui.horizontal_wrapped(|ui| {
                                    ui.label(RichText::new(ex.title).size(15.0).strong().color(p.text_primary));
                                    ui.label(RichText::new(ex.category).size(12.0).color(p.text_muted));
                                });
                                ui.label(RichText::new(ex.subtitle).size(13.0).color(p.text_secondary));
                                ui.add_space(3.0);
                                ui.horizontal_wrapped(|ui| {
                                    if !available {
                                        ui.colored_label(p.text_muted, "示例文件缺失");
                                        return;
                                    }
                                    if ex.plan_ext.is_some() {
                                        let coupled = env.sediment_examples.contains(&ex.id);
                                        let title = match (ex.mode_hint, coupled) {
                                            ("2d", true) => "水沙联算",
                                            ("2d", false) => "计算流场",
                                            _ => "计算水面线",
                                        };
                                        if ui.add_enabled(!running, Button::new(RichText::new(title).color(p.accent))
                                            .fill(p.accent_soft).stroke(Stroke::NONE)).clicked() {
                                            let mode = if coupled { RunMode::Coupled } else { RunMode::Plan };
                                            action = Some(OverviewAction::RunExampleSandbox(ex, mode));
                                        }
                                        if coupled && ui.add_enabled(!running, Button::new("仅算水力")).clicked() {
                                            action = Some(OverviewAction::RunExampleSandbox(ex, RunMode::HydraulicsOnly));
                                        }
                                    }
                                    let open_label = match ex.mode_hint {
                                        "2d" => "查看网格",
                                        "dss" => "浏览记录",
                                        "siam" => "计算泥沙收支",
                                        _ => return,
                                    };
                                    if ui.button(open_label).clicked() {
                                        action = Some(OverviewAction::OpenExample(ex));
                                    }
                                });
                            });
                        });
                    });
                }
            });
            ui.add_space(6.0);
        }
        if env.engines_ready_count() < env.engines.len() {
            for module in env.engines.iter().filter(|m| m.path.is_none()) {
                ui.colored_label(p.warning, format!("{}模块暂不可用", module.role));
            }
        }
    });
    action
}
