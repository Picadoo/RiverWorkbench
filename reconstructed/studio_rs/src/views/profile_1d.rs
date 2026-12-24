//! Iconic HEC-RAS 1D Water Surface Profile + Interactive Cross-Section Cut Studio.
//! Displays filled luminous water over riverbed terrain in both Longitudinal Profile
//! and River Cross-Section views, paired with downstream discharge distribution.

use crate::ffi::hdf5::{level_text, time_axis, valid_level, Profile1DData, SectionLocation};
use crate::theme::{self, Palette};
use egui::{Color32, RichText, Stroke, Ui};
use egui_plot::{Legend, Line, LineStyle, Plot, PlotPoints, PlotUi, Points, Polygon, VLine};

pub struct Profile1DState {
    pub data: Option<Profile1DData>,
    pub active_row: usize,
    pub selected_xs: usize,
    pub show_all_profiles: bool,
    pub show_egl: bool,
    pub playing: bool,
    pub play_accum: f64,
}

impl Default for Profile1DState {
    fn default() -> Self {
        Self {
            data: None,
            active_row: 0,
            selected_xs: 0,
            show_all_profiles: true,
            show_egl: true,
            playing: false,
            play_accum: 0.0,
        }
    }
}

impl Profile1DState {
    pub fn set_data(&mut self, data: Profile1DData) {
        self.active_row = 0;
        self.play_accum = 0.0;
        self.selected_xs = data.n_xs / 2;
        self.show_all_profiles = !data.is_unsteady && data.n_profiles_or_frames <= 6;
        self.playing = false;
        self.data = Some(data);
    }

    pub fn tick_playback(&mut self, dt_sec: f64) -> bool {
        let Some(ref d) = self.data else {
            return false;
        };
        if !self.playing || !d.is_unsteady || d.n_profiles_or_frames <= 1 {
            return false;
        }
        self.play_accum += dt_sec * 8.0;
        if self.play_accum >= 1.0 {
            let step = self.play_accum.floor() as usize;
            self.play_accum -= step as f64;
            self.active_row = (self.active_row + step) % d.n_profiles_or_frames;
        }
        true
    }
}

fn reach_label(location: &SectionLocation) -> String {
    match (location.river.as_str(), location.reach.as_str()) {
        ("", "") => "未命名河段".into(),
        ("", reach) => reach.into(),
        (river, reach) if reach.is_empty() || river == reach => river.into(),
        (river, reach) => format!("{river} · {reach}"),
    }
}

fn section_label(locations: &[SectionLocation], index: usize) -> String {
    let number = index + 1;
    let Some(location) = locations.get(index) else { return format!("断面 {number}") };
    let station = location.station.trim();
    if station.is_empty() {
        return format!("断面 {number}");
    }
    let (station, kind) = match station.strip_suffix('*') {
        Some(value) => (value.trim(), "插值断面"),
        None => (station, "断面"),
    };
    let leading_zero = if station.starts_with('.') { "0" } else { "" };
    format!("{kind} {number} · 桩号 {leading_zero}{station}")
}

fn select_section(ui: &mut Ui, data: &Profile1DData, selected: &mut usize) {
    let locations = &data.locations;
    if locations.len() != data.n_xs || locations.is_empty() {
        let mut number = *selected + 1;
        ui.label("横断面");
        if ui.add(egui::Slider::new(&mut number, 1..=data.n_xs)).changed() {
            *selected = number - 1;
        }
        return;
    }

    let mut starts = vec![0];
    starts.extend((1..locations.len()).filter(|&i| starts_reach(locations, i)));
    let mut reach = starts.partition_point(|&i| i <= *selected) - 1;
    if starts.len() > 1 {
        ui.label("河段");
        egui::ComboBox::from_id_salt("profile_reach")
            .selected_text(reach_label(&locations[*selected]))
            .show_ui(ui, |ui| {
                for (index, &start) in starts.iter().enumerate() {
                    if ui.selectable_value(&mut reach, index, reach_label(&locations[start])).changed() {
                        *selected = start;
                    }
                }
            });
    } else if !locations[0].river.is_empty() || !locations[0].reach.is_empty() {
        ui.label(reach_label(&locations[0]));
    }
    let start = starts[reach];
    let end = starts.get(reach + 1).copied().unwrap_or(locations.len());
    egui::ComboBox::from_id_salt(("profile_station", start))
        .selected_text(section_label(locations, *selected))
        .show_ui(ui, |ui| {
            for index in start..end {
                ui.selectable_value(selected, index, section_label(locations, index));
            }
        });
    if end > start + 1 {
        let mut number = *selected + 1;
        ui.spacing_mut().slider_width = 125.0;
        if ui.add(egui::Slider::new(&mut number, start+1..=end).show_value(false))
            .on_hover_text("沿当前河段切换断面").changed() {
            *selected = number - 1;
        }
    }
}

pub fn render(ui: &mut Ui, p: &Palette, st: &mut Profile1DState) {
    let Some(ref d) = st.data else {
        ui.centered_and_justified(|ui| {
            theme::card_frame(p).show(ui, |ui| {
                ui.vertical_centered(|ui| {
                    ui.label(
                        RichText::new("一维剖面")
                            .size(15.5)
                            .strong()
                            .color(p.text_primary),
                    );
                    ui.add_space(6.0);
                    ui.label(
                        RichText::new("从工程列表运行一维示例，或打开包含断面水位的计算结果")
                            .color(p.text_secondary),
                    );
                });
            });
        });
        return;
    };

    let row = st.active_row.min(d.n_profiles_or_frames.saturating_sub(1));
    let n_xs = d.n_xs;
    if st.selected_xs >= n_xs && n_xs > 0 {
        st.selected_xs = n_xs - 1;
    }

    theme::card_frame(p).show(ui, |ui| {
        ui.set_min_width(ui.available_width());
        ui.horizontal_wrapped(|ui| {
            theme::pill(ui, if d.is_unsteady { "非恒定流" } else { "恒定流" }, p.success, p.success_soft);
            ui.label(format!("{n_xs} 个断面"));
            if d.is_unsteady && d.n_profiles_or_frames > 1 {
                if ui.button(if st.playing { "暂停" } else { "播放" }).clicked() { st.playing = !st.playing; }
                ui.spacing_mut().slider_width = 150.0;
                if ui.add(egui::Slider::new(&mut st.active_row, 0..=d.n_profiles_or_frames-1).show_value(false)).changed() {
                    st.playing = false;
                }
                ui.label(&d.profile_labels[st.active_row]);
            } else {
                egui::ComboBox::from_id_salt("profile_selection").selected_text(&d.profile_labels[row])
                    .show_ui(ui, |ui| {
                        for (index, label) in d.profile_labels.iter().enumerate() {
                            ui.selectable_value(&mut st.active_row, index, label);
                        }
                    });
                if !d.is_unsteady && d.n_profiles_or_frames > 1 {
                    ui.checkbox(&mut st.show_all_profiles, "叠加全部水面线");
                }
            }
            if !d.egl.is_empty() {
                ui.checkbox(&mut st.show_egl, "能量线").on_hover_text("水面高程与流速水头之和");
            }
        });
        ui.add_space(4.0);
        let start = st.active_row * n_xs;
        let max_depth = d.wse[start..start+n_xs].iter().zip(d.bed_at(st.active_row))
            .filter(|&(&ws, &bed)| valid_level(ws) && valid_level(bed))
            .map(|(&ws, &bed)| (ws - bed).max(0.0)).reduce(f32::max);
        let max_q = d.flow.get(start..start+n_xs).and_then(|values| values.iter().copied()
            .filter(|&v| valid_level(v)).map(f32::abs).reduce(f32::max));
        ui.horizontal_wrapped(|ui| {
            if let Some(depth) = max_depth { ui.label(format!("最大水深  {depth:.2} {}", d.units.length())); }
            if let Some(q) = max_q { ui.label(format!("最大流量（绝对值）  {q:.2} {}", d.units.flow())); }
            select_section(ui, d, &mut st.selected_xs);
        });
    });
    let row = st.active_row;
    let bed = d.bed_at(row);
    ui.add_space(10.0);

    let avail_h = ui.available_height();
    let top_h = (avail_h * 0.54).max(230.0);
    let bot_h = (avail_h - top_h - 14.0).max(190.0);

    let curve_palette = [
        p.accent,
        p.warning,
        Color32::from_rgb(167, 139, 250),
        p.success,
        p.danger,
        Color32::from_rgb(45, 212, 191),
    ];

    // 1. Longitudinal Water Surface Profile (with translucent filled water body!)
    theme::card_frame(p).show(ui, |ui| {
        ui.set_min_width(ui.available_width());
        ui.label(
            RichText::new("纵剖面 · 点击图中位置选择横断面")
                .size(13.0)
                .strong()
                .color(p.text_primary),
        );
        ui.add_space(4.0);
        let profile = Plot::new(("profile_1d_wse", &d.file_path))
            .height(top_h - 52.0)
            .legend(Legend::default())
            .label_formatter(|_, point| {
                let xs = point.x.round().clamp(1.0, n_xs as f64) as usize - 1;
                let water = level_text(Some(d.wse[row * n_xs + xs]), d.units.length());
                let ground = level_text(Some(bed[xs]), d.units.length());
                format!("{}\n当前水位  {water}\n最低河床高程  {ground}", section_label(&d.locations, xs))
            })
            .x_axis_label("断面序号")
            .y_axis_label(format!("高程 ({})", d.units.length()))
            .show(ui, |plot_ui| {
                // Draw strips only between adjacent valid cross sections.
                let base = bed.iter().copied().filter(|&z| valid_level(z)).reduce(f32::min);
                if let Some(base) = base {
                    let floor = base as f64 - 3.5;
                    for (xs, pair) in bed.windows(2).enumerate() {
                        if starts_reach(&d.locations, xs + 1) { continue; }
                        let (z0, z1) = (pair[0], pair[1]);
                        if !valid_level(z0) || !valid_level(z1) { continue; }
                        let x = (xs + 1) as f64;
                        let floor_strip = vec![[x, z0 as f64], [x+1., z1 as f64], [x+1., floor], [x, floor]];
                        plot_ui.polygon(Polygon::new(PlotPoints::from(floor_strip)).fill_color(p.earth_fill).stroke(Stroke::NONE));
                        let w0 = d.wse[row*n_xs + xs];
                        let w1 = d.wse[row*n_xs + xs + 1];
                        if valid_level(w0) && valid_level(w1) && (w0 > z0 || w1 > z1) {
                            let strip = vec![[x, w0.max(z0) as f64], [x+1., w1.max(z1) as f64], [x+1., z1 as f64], [x, z0 as f64]];
                            plot_ui.polygon(Polygon::new(PlotPoints::from(strip)).fill_color(p.water_fill).stroke(Stroke::NONE));
                        }
                    }
                    for points in profile_segments(bed, &d.locations) {
                        draw_segment(plot_ui, points, "最低河床高程", p.earth_stroke, 2.0);
                    }
                }

                // Water surface curves
                let rows_to_draw: Vec<usize> = if st.show_all_profiles && !d.is_unsteady {
                    (0..d.n_profiles_or_frames).collect()
                } else {
                    vec![row]
                };

                for (ci, &r_idx) in rows_to_draw.iter().enumerate() {
                    let col = if r_idx == row {
                        p.accent
                    } else {
                        curve_palette[(ci + 1) % curve_palette.len()]
                    };
                    let lbl = d
                        .profile_labels
                        .get(r_idx)
                        .cloned()
                        .unwrap_or_else(|| format!("方案 {}", r_idx + 1));
                    let values = &d.wse[r_idx * n_xs..(r_idx + 1) * n_xs];
                    for points in profile_segments(values, &d.locations) {
                        let label = if r_idx == row || d.n_profiles_or_frames <= 6 {
                            format!("水位 · {lbl}")
                        } else { String::new() };
                        draw_segment(plot_ui, points, &label, col, if r_idx == row { 2.6 } else { 1.5 });
                    }
                }
                if st.show_egl && d.egl.len() >= (row + 1) * n_xs {
                    for points in profile_segments(&d.egl[row*n_xs..(row+1)*n_xs], &d.locations) {
                        plot_ui.line(Line::new(points).name("能量线").color(p.warning)
                            .style(LineStyle::dashed_dense()).width(1.6));
                    }
                }
                // Selected cross-section indicator marker
                plot_ui.vline(
                    VLine::new((st.selected_xs + 1) as f64)
                        .color(p.accent.linear_multiply(0.65))
                        .style(LineStyle::dashed_loose())
                        .width(1.2),
                );
                plot_ui.pointer_coordinate()
            });
        if profile.response.clicked() {
            if let Some(point) = profile.inner {
                st.selected_xs = point.x.round().clamp(1.0, n_xs as f64) as usize - 1;
                ui.ctx().request_repaint();
            }
        }
    });

    ui.add_space(10.0);

    let xs_idx = st.selected_xs.min(n_xs.saturating_sub(1));
    if d.flow.len() >= (row + 1) * n_xs {
        ui.columns(2, |cols| {
            render_cross_section_card(&mut cols[0], p, d, row, xs_idx, bot_h);
            render_discharge_card(&mut cols[1], p, d, row, xs_idx, bot_h);
        });
    } else {
        render_cross_section_card(ui, p, d, row, xs_idx, bot_h);
    }
}

fn render_section_history(ui: &mut Ui, p: &Palette, d: &Profile1DData, row: usize, xs: usize, height: f32) {
    let (factor, label) = time_axis(&d.times, true);
    Plot::new(("section_history", &d.file_path, xs))
        .height(height.max(100.0))
        .legend(Legend::default())
        .label_formatter(|name, point| {
            format!("{label}  {:.3}\n{name}  {:.3} {}", point.x, point.y, d.units.length())
        })
        .x_axis_label(label)
        .y_axis_label(format!("高程 ({})", d.units.length()))
        .show(ui, |plot| {
            for (bed, name, color) in [(true, "最低河床高程", p.earth_stroke), (false, "水位", p.accent)] {
                let mut segment = Vec::new();
                for (frame, &day) in d.times.iter().enumerate() {
                    let z = if bed { d.bed_at(frame)[xs] } else { d.wse[frame * d.n_xs + xs] };
                    if valid_level(z) {
                        segment.push([day * factor, f64::from(z)]);
                    }
                    if (!valid_level(z) || frame + 1 == d.times.len()) && !segment.is_empty() {
                        draw_segment(plot, std::mem::take(&mut segment), name, color, 2.0);
                    }
                }
            }
            plot.vline(VLine::new(d.times[row] * factor).color(p.warning).width(1.2));
        });
}

fn render_cross_section_card(
    ui: &mut Ui,
    p: &Palette,
    d: &Profile1DData,
    row: usize,
    xs_idx: usize,
    card_h: f32,
) {
    let geometry = d.section_at(row, xs_idx);
    let ws = d
        .wse
        .get(row * d.n_xs + xs_idx)
        .copied()
        .unwrap_or(f32::NAN) as f64;
    let bed = d.bed_at(row)[xs_idx];
    let water = valid_level(ws as f32).then_some(ws as f32);
    let depth = water.filter(|_| valid_level(bed)).map(|w| (w - bed).max(0.0));
    theme::card_frame(p).show(ui, |ui| {
        ui.set_min_width(ui.available_width());
        ui.horizontal_wrapped(|ui| {
            ui.strong(format!("断面 {}", xs_idx + 1));
            ui.colored_label(p.accent, format!("水位 {} · 水深 {}",
                level_text(water, d.units.length()), level_text(depth, d.units.length())));
        });
        ui.add_space(4.0);
        let Some(geom) = geometry else {
            ui.colored_label(p.text_secondary, "该时段缺少横断面地形");
            if d.has_moving_bed() && d.times.len() > 1 {
                render_section_history(ui, p, d, row, xs_idx, card_h - 76.0);
            }
            return;
        };

        let min_z = geom
            .iter()
            .map(|pt| pt[1])
            .fold(f64::INFINITY, f64::min);
        let floor_z = if min_z.is_finite() { min_z - 2.5 } else { 0.0 };

        Plot::new(("profile_1d_xs_cut", &d.file_path, xs_idx))
            .label_formatter(|_, point| {
                let unit = d.units.length();
                format!("横向距离  {:.2} {unit}\n高程  {:.3} {unit}", point.x, point.y)
            })
            .height((card_h - 56.0).max(120.0))
            .legend(Legend::default())
            .x_axis_label(format!("横向距离 ({})", d.units.length()))
            .y_axis_label(format!("高程 ({})", d.units.length()))
            .show(ui, |plot_ui| {
                // Per-segment convex trapezoid ground fill (zero concave triangulation artifacts!)
                for seg in geom.windows(2) {
                    let (x0, z0) = (seg[0][0], seg[0][1]);
                    let (x1, z1) = (seg[1][0], seg[1][1]);
                    if (x1 - x0).abs() > 1e-9 {
                        let quad = vec![[x0, z0], [x1, z1], [x1, floor_z], [x0, floor_z]];
                        plot_ui.polygon(
                            Polygon::new(PlotPoints::from(quad))
                                .fill_color(p.earth_fill)
                                .stroke(Stroke::NONE),
                        );
                    }
                }

                // Per-segment convex trapezoid submerged water fill + crisp water surface spans
                if ws.is_finite() && ws.abs() < 1e20 {
                    let (water_strips, surface_spans) = build_water_strips(geom, ws);
                    for strip in water_strips {
                        plot_ui.polygon(
                            Polygon::new(PlotPoints::from(strip))
                                .fill_color(p.water_fill)
                                .stroke(Stroke::NONE),
                        );
                    }
                    for (si, (xa, xb)) in surface_spans.into_iter().enumerate() {
                        let line = Line::new(PlotPoints::from(vec![[xa, ws], [xb, ws]]))
                            .color(p.accent)
                            .width(2.4);
                        if si == 0 {
                            plot_ui.line(line.name("水面线"));
                        } else {
                            plot_ui.line(line);
                        }
                    }
                }

                // Crisp ground cross-section outline drawn cleanly on top
                plot_ui.line(
                    Line::new(PlotPoints::from(geom.to_vec()))
                        .name("断面地形")
                        .color(p.earth_stroke)
                        .width(2.2),
                );
            });
    });
}

fn render_discharge_card(
    ui: &mut Ui,
    p: &Palette,
    d: &Profile1DData,
    row: usize,
    xs: usize,
    card_h: f32,
) {
    theme::card_frame(p).show(ui, |ui| {
        ui.set_min_width(ui.available_width());
        ui.horizontal_wrapped(|ui| {
            ui.strong("沿程流量");
            let flow = level_text(Some(d.flow[row * d.n_xs + xs]), d.units.flow());
            ui.colored_label(p.success, format!("断面 {}  {flow}", xs + 1));
        });
        ui.add_space(4.0);
        Plot::new(("profile_1d_flow", &d.file_path))
            .height((card_h - 56.0).max(120.0))
            .label_formatter(|_, point| {
                let index = point.x.round().clamp(1.0, d.n_xs as f64) as usize - 1;
                let flow = level_text(Some(d.flow[row * d.n_xs + index]), d.units.flow());
                format!("{}\n流量  {flow}", section_label(&d.locations, index))
            })
            .x_axis_label("断面序号")
            .y_axis_label(format!("流量 ({})", d.units.flow()))
            .show(ui, |plot_ui| {
                for points in profile_segments(&d.flow[row*d.n_xs..(row+1)*d.n_xs], &d.locations) {
                    draw_segment(plot_ui, points, "断面流量", p.success, 2.2);
                }
                plot_ui.vline(VLine::new((xs + 1) as f64).color(p.accent).style(LineStyle::dashed_loose()));
            });
    });
}

fn draw_segment(plot: &mut PlotUi<'_>, points: Vec<[f64; 2]>, label: &str, color: Color32, width: f32) {
    if points.len() == 1 {
        plot.points(Points::new(points).name(label).color(color).radius(2.5));
    } else {
        plot.line(Line::new(points).name(label).color(color).width(width));
    }
}

fn starts_reach(locations: &[SectionLocation], index: usize) -> bool {
    if index == 0 || index >= locations.len() { return false; }
    let previous = &locations[index - 1];
    let current = &locations[index];
    current.river != previous.river || current.reach != previous.reach
}

fn profile_segments(values: &[f32], locations: &[SectionLocation]) -> Vec<Vec<[f64; 2]>> {
    let mut segments = Vec::new();
    let mut points = Vec::new();
    for (index, &value) in values.iter().enumerate() {
        if (!valid_level(value) || starts_reach(locations, index)) && !points.is_empty() {
            segments.push(std::mem::take(&mut points));
        }
        if valid_level(value) { points.push([(index + 1) as f64, value as f64]); }
    }
    if !points.is_empty() { segments.push(points); }
    segments
}

#[test]
fn station_labels_preserve_precision_and_explain_interpolation() {
    let locations = ["227.85*", ".2802", "0.20", ""].map(|station| SectionLocation {
        river: "Main".into(), reach: "Upper".into(), station: station.into(),
    });
    assert_eq!(section_label(&locations, 0), "插值断面 1 · 桩号 227.85");
    assert_eq!(section_label(&locations, 1), "断面 2 · 桩号 0.2802");
    assert_eq!(section_label(&locations, 2), "断面 3 · 桩号 0.20");
    assert_eq!(section_label(&locations, 3), "断面 4");
}

#[test]
fn missing_values_break_lines_without_changing_section_numbers() {
    let data = [-3.0, -2.0, f32::NAN, 0.0, 2.0, -3.4e38];
    assert_eq!(profile_segments(&data, &[]), vec![vec![[1.,-3.],[2.,-2.]],vec![[4.,0.],[5.,2.]]]);
}

#[test]
fn profiles_do_not_connect_distinct_rivers_or_reaches() {
    let locations = [("A", "1"), ("A", "1"), ("A", "2"), ("B", "2")].map(|(river, reach)| {
        SectionLocation { river: river.into(), reach: reach.into(), station: String::new() }
    });
    assert_eq!(profile_segments(&[1., 2., 3., 4.], &locations),
        vec![vec![[1.,1.],[2.,2.]], vec![[3.,3.]], vec![[4.,4.]]]);
}

fn build_water_strips(geom: &[[f64; 2]], wse: f64) -> (Vec<Vec<[f64; 2]>>, Vec<(f64, f64)>) {
    let mut strips = Vec::new();
    let mut spans: Vec<(f64, f64)> = Vec::new();

    let mut push_span = |xa: f64, xb: f64| {
        if (xb - xa).abs() <= 1e-9 {
            return;
        }
        if let Some(last) = spans.last_mut() {
            if (xa - last.1).abs() < 1e-6 {
                last.1 = xb;
                return;
            }
        }
        spans.push((xa, xb));
    };

    for w in geom.windows(2) {
        let (x0, z0) = (w[0][0], w[0][1]);
        let (x1, z1) = (w[1][0], w[1][1]);
        let wet0 = z0 < wse;
        let wet1 = z1 < wse;

        if wet0 && wet1 {
            strips.push(vec![[x0, wse], [x1, wse], [x1, z1], [x0, z0]]);
            push_span(x0, x1);
        } else if !wet0 && wet1 {
            let denom = z1 - z0;
            if denom.abs() > 1e-12 {
                let t = ((wse - z0) / denom).clamp(0.0, 1.0);
                let xm = x0 + t * (x1 - x0);
                strips.push(vec![[xm, wse], [x1, wse], [x1, z1]]);
                push_span(xm, x1);
            }
        } else if wet0 && !wet1 {
            let denom = z1 - z0;
            if denom.abs() > 1e-12 {
                let t = ((wse - z0) / denom).clamp(0.0, 1.0);
                let xm = x0 + t * (x1 - x0);
                strips.push(vec![[x0, wse], [xm, wse], [x0, z0]]);
                push_span(x0, xm);
            }
        }
    }
    (strips, spans)
}
