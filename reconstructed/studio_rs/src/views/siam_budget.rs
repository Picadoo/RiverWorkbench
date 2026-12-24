//! Native SIAM Sediment Budget & Interactive Scenario What-If Dashboard.
//! Calls our standalone Fortran 2008 / C11 `SIAM_cli.exe` (~10 ms latency).

use crate::runner::SiamRunResult;
use crate::theme::{self, Palette};
use egui::{CornerRadius, RichText, Stroke, Ui};
use egui_plot::{Bar, BarChart, Legend, Plot};
use std::path::PathBuf;

pub struct SiamState {
    pub input_path: Option<PathBuf>,
    pub supply_scale: f64,
    pub result: Option<SiamRunResult>,
    pub last_error: Option<String>,
}

impl Default for SiamState {
    fn default() -> Self {
        Self {
            input_path: None,
            supply_scale: 1.0,
            result: None,
            last_error: None,
        }
    }
}

pub enum SiamAction {
    RunHickahalaDemo,
    OpenSiamDialog,
    RerunWithScale(f64),
}

pub fn render(ui: &mut Ui, p: &Palette, st: &mut SiamState) -> Option<SiamAction> {
    let mut action = None;

    // Top control card
    theme::card_frame(p).show(ui, |ui| {
        ui.set_min_width(ui.available_width());
        ui.horizontal_wrapped(|ui| {
            theme::pill(ui, "泥沙预算", p.success, p.success_soft);
            if st.input_path.is_none() {
                ui.label(
                    RichText::new("河网泥沙收支与冲淤平衡分析")
                        .color(p.text_secondary),
                );
            }

            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if ui
                    .add(
                        egui::Button::new(RichText::new("打开文件").size(12.5))
                            .corner_radius(CornerRadius::same(7)),
                    )
                    .clicked()
                {
                    action = Some(SiamAction::OpenSiamDialog);
                }
                if ui
                    .add(
                        egui::Button::new(
                            RichText::new("加载示例流域")
                                .size(12.5)
                                .color(p.accent),
                        )
                        .fill(p.accent_soft)
                        .stroke(Stroke::new(1.0, p.accent))
                        .corner_radius(CornerRadius::same(7)),
                    )
                    .clicked()
                {
                    action = Some(SiamAction::RunHickahalaDemo);
                }
            });
        });

        if st.input_path.is_some() {
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.label(
                    RichText::new("来沙系数")
                        .size(12.5)
                        .color(p.text_secondary),
                );
                let mut sc = st.supply_scale;
                let resp = ui.add(
                    egui::Slider::new(&mut sc, 0.25..=2.0)
                        .step_by(0.05)
                        .suffix("×"),
                );
                if resp.changed() {
                    st.supply_scale = sc;
                }
                if resp.drag_stopped() || (resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter))) {
                    action = Some(SiamAction::RerunWithScale(st.supply_scale));
                }
                if ui
                    .add(
                        egui::Button::new(RichText::new("计算").size(12.0).color(p.accent))
                            .fill(p.accent_soft)
                            .corner_radius(CornerRadius::same(6)),
                    )
                    .clicked()
                {
                    action = Some(SiamAction::RerunWithScale(st.supply_scale));
                }
                if (st.supply_scale - 1.0).abs() > 1e-3 && ui.small_button("重置").clicked() {
                    st.supply_scale = 1.0;
                    action = Some(SiamAction::RerunWithScale(1.0));
                }
            });
        }
    });

    if let Some(ref err) = st.last_error {
        ui.add_space(8.0);
        theme::card_frame(p).show(ui, |ui| {
            ui.label(RichText::new(err).color(p.danger));
        });
        return action;
    }

    let Some(ref res) = st.result else {
        ui.add_space(24.0);
        ui.vertical_centered(|ui| {
            ui.label(
                RichText::new("打开泥沙输入文件，或加载示例流域查看各河段冲淤量")
                    .size(14.0)
                    .color(p.text_muted),
            );
        });
        return action;
    };

    ui.add_space(10.0);

    // 4 KPI Cards
    if (st.supply_scale - res.supply_scale).abs() > 1e-6 {
        ui.colored_label(p.warning, "来沙系数已调整，请点击计算更新结果");
        return action;
    }
    let total_load = res.total_washload_tpy + res.total_bed_material_tpy;
    let wash_pct = if total_load > 0.0 {
        format!("{:.1}%", res.total_washload_tpy * 100.0 / total_load)
    } else { "无输出".to_owned() };
    ui.columns(4, |cols| {
        theme::kpi_card(
            &mut cols[0],
            p,
            "本地来沙总量",
            &format!("{:.0}", res.total_supply_tpy),
            "吨/年",
            p.accent,
        );
        theme::kpi_card(
            &mut cols[1],
            p,
            "出口冲泻质占比",
            &wash_pct,
            &format!("冲泻质 {:.0} · 床沙 {:.0} 吨/年", res.total_washload_tpy, res.total_bed_material_tpy),
            p.text_primary,
        );
        theme::kpi_card(
            &mut cols[2],
            p,
            "河段冲淤统计",
            &format!("{} 淤 / {} 冲", res.aggrading_count, res.degrading_count),
            &format!("共 {} 个河段 · 系数 {:.2}×", res.reaches.len(), res.supply_scale),
            p.warning,
        );
        theme::kpi_card(
            &mut cols[3],
            p,
            "质量守恒误差",
            &if res.mass_bal_rel_err.abs() < 1e-6 { "< 0.0001%".to_string() } else { format!("{:.4}%", res.mass_bal_rel_err.abs() * 100.0) },
            "相对闭合差",
            p.text_primary,
        );
    });

    ui.add_space(10.0);

    egui::ScrollArea::vertical()
        .auto_shrink([false, false])
        .show(ui, |ui| {
            // Bar chart of local balance per reach
            theme::card_frame(p).show(ui, |ui| {
                ui.set_min_width(ui.available_width());
                ui.label(
                    RichText::new("各河段泥沙收支 · 正值表示淤积，负值表示冲刷")
                        .size(13.0)
                        .strong()
                        .color(p.text_primary),
                );
                ui.add_space(6.0);

                let mut agg_bars = Vec::new();
                let mut deg_bars = Vec::new();
                for (i, r) in res.reaches.iter().enumerate() {
                    let b = Bar::new((i + 1) as f64, r.local_balance_tpy)
                        .width(0.58)
                        .name(&r.name);
                    if r.local_balance_tpy >= 0.0 {
                        agg_bars.push(b);
                    } else {
                        deg_bars.push(b);
                    }
                }

                Plot::new("siam_balance_bars")
                    .height(230.0)
                    .legend(Legend::default())
                    .x_axis_label("河段序号")
                    .y_axis_label("净收支 (吨/年)")
                    .show(ui, |plot_ui| {
                        if !agg_bars.is_empty() {
                            plot_ui.bar_chart(
                                BarChart::new(agg_bars)
                                    .name("淤积")
                                    .color(p.warning),
                            );
                        }
                        if !deg_bars.is_empty() {
                            plot_ui.bar_chart(
                                BarChart::new(deg_bars)
                                    .name("冲刷")
                                    .color(p.accent),
                            );
                        }
                    });
            });

            ui.add_space(10.0);

            // Clean Full-Width Reach Budget Table
            theme::card_frame(p).show(ui, |ui| {
                ui.set_min_width(ui.available_width());
                ui.label(
                    RichText::new("河段泥沙收支明细 (吨/年)")
                        .size(13.5)
                        .strong()
                        .color(p.text_primary),
                );
                ui.add_space(6.0);

                let col_gap = ((ui.available_width() - 620.0) / 6.0).clamp(18.0, 72.0);
                egui::ScrollArea::horizontal().show(ui, |ui| {
                egui::Grid::new("siam_reach_table")
                    .num_columns(7)
                    .spacing([col_gap, 9.0])
                    .striped(true)
                    .show(ui, |ui| {
                        for h in [
                            "河段",
                            "本地来沙",
                            "上游入沙",
                            "输沙能力",
                            "出流总沙",
                            "净平衡",
                            "冲淤状态",
                        ] {
                            ui.label(RichText::new(h).strong().color(p.text_secondary));
                        }
                        ui.end_row();

                        for (index, r) in res.reaches.iter().enumerate() {
                            ui.label(RichText::new(format!("{}  {}", index + 1, r.name)).strong().color(p.text_primary));
                            ui.label(RichText::new(format!("{:.1}", r.local_supply_tpy)).monospace());
                            ui.label(RichText::new(format!("{:.1}", r.upstream_in_tpy)).monospace());
                            ui.label(RichText::new(format!("{:.1}", r.capacity_tpy)).monospace());
                            ui.label(RichText::new(format!("{:.1}", r.outflow_tpy)).monospace());
                            ui.label(
                                RichText::new(format!("{:+.1}", r.local_balance_tpy))
                                    .monospace()
                                    .color(if r.local_balance_tpy >= 0.0 {
                                        p.warning
                                    } else {
                                        p.accent
                                    }),
                            );
                            if r.local_balance_tpy > 1e-3 {
                                theme::pill(ui, "淤积", p.warning, p.warning_soft);
                            } else if r.local_balance_tpy < -1e-3 {
                                theme::pill(ui, "冲刷", p.accent, p.accent_soft);
                            } else {
                                theme::pill(ui, "平衡", p.success, p.success_soft);
                            }
                            ui.end_row();
                        }
                    });
                });
            });
        });

    action
}
