//! Crown-Jewel GPU-Accelerated 2D Unsteady Mesh Canvas & Cell Hydrograph Inspector.
//! Renders up to 20,000+ unstructured 2D polygons in a single batched `egui::Mesh` at 60-120 FPS.

use crate::ffi::elapsed_label;
use crate::ffi::hdf5::{elevation_text, level_text, time_axis, Mesh2DData, Units};
use crate::theme::{self, Colormap, Palette, ThemeMode};
use egui::{
    epaint::Vertex, Color32, CornerRadius, Mesh, Pos2, Rect, RichText, Sense, Shape, Stroke, Ui,
    Vec2,
};
use egui_plot::{Line, Plot, Points, VLine};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Field2D {
    Depth,
    WaterSurface,
    BedElevation,
}

impl Field2D {
    pub fn label(self) -> &'static str {
        match self {
            Field2D::Depth => "水深",
            Field2D::WaterSurface => "水位",
            Field2D::BedElevation => "地形",
        }
    }
}

pub struct Flow2DState {
    pub mesh: Option<Mesh2DData>,
    pub frame: usize,
    pub playing: bool,
    pub speed_fps: f32,
    pub play_accum: f64,
    pub field: Field2D,
    pub colormap: Colormap,
    pub show_wireframe: bool,
    pub selected_gate: Option<usize>,
    pub zoom: f32,
    pub pan: Vec2,
    pub selected_cell: Option<usize>,
    pub hovered_cell: Option<usize>,
    cell_query: String,
    invalid_cell: bool,
    center_selection: bool,
}

impl Default for Flow2DState {
    fn default() -> Self {
        Self {
            mesh: None,
            frame: 0,
            playing: false,
            speed_fps: 8.0,
            play_accum: 0.0,
            field: Field2D::Depth,
            colormap: Colormap::HydroBlue,
            show_wireframe: false,
            selected_gate: None,
            zoom: 1.0,
            pan: Vec2::ZERO,
            selected_cell: None,
            hovered_cell: None,
            cell_query: String::new(),
            invalid_cell: false,
            center_selection: false,
        }
    }
}

impl Flow2DState {
    pub fn set_mesh(&mut self, data: Mesh2DData) {
        self.field = match (data.n_frames, data.has_bed_elev) {
            (0, _) => Field2D::BedElevation,
            (_, true) => Field2D::Depth,
            (_, false) => Field2D::WaterSurface,
        };
        self.frame = 0;
        self.play_accum = 0.0;
        self.playing = false;
        self.zoom = 1.0;
        self.pan = Vec2::ZERO;
        self.selected_cell = None;
        self.selected_gate = None;
        self.hovered_cell = None;
        self.cell_query.clear();
        self.invalid_cell = false;
        self.center_selection = false;
        self.mesh = Some(data);
    }

    pub fn reset_view(&mut self) {
        self.zoom = 1.0;
        self.pan = Vec2::ZERO;
    }

    pub fn inspect_swing(&mut self) {
        let Some(swing) = self.mesh.as_ref().and_then(|mesh| mesh.stage_swing) else { return };
        self.frame = swing.frame;
        self.playing = false;
        self.cell_query = (swing.cell + 1).to_string();
        self.invalid_cell = false;
        self.selected_cell = Some(swing.cell);
        self.center_selection = true;
    }

    pub fn tick_playback(&mut self, dt_sec: f64) -> bool {
        let Some(ref m) = self.mesh else {
            return false;
        };
        if !self.playing || m.n_frames <= 1 {
            return false;
        }
        self.play_accum += dt_sec * (self.speed_fps as f64);
        if self.play_accum >= 1.0 {
            let step = self.play_accum.floor() as usize;
            self.play_accum -= step as f64;
            self.frame = (self.frame + step) % m.n_frames;
            return true;
        }
        true
    }
}

pub fn render(
    ui: &mut Ui,
    p: &Palette,
    mode: ThemeMode,
    st: &mut Flow2DState,
) -> Option<String> {
    let mut switch_area: Option<String> = None;

    if st.mesh.is_none() {
        ui.centered_and_justified(|ui| {
            theme::card_frame(p).show(ui, |ui| {
                ui.vertical_centered(|ui| {
                    ui.label(
                        RichText::new("二维流场")
                            .size(15.5)
                            .strong()
                            .color(p.text_primary),
                    );
                    ui.add_space(6.0);
                    ui.label(
                        RichText::new("从工程列表选择示例，或打开二维网格或计算结果文件")
                            .color(p.text_secondary),
                    );
                });
            });
        });
        return None;
    }

    // Optional right-hand cell hydrograph drawer when a cell is selected
    let show_inspector = st.selected_cell.is_some();
    let compact = ui.available_width() < 725.0;
    if show_inspector && !compact {
        egui::SidePanel::right("cell_hydro_inspector")
            .resizable(true)
            .default_width(300.0)
            .max_width((ui.available_width() - 440.0).max(280.0))
            .min_width(280.0)
            .frame(
                egui::Frame::new()
                    .fill(p.sidebar_bg)
                    .stroke(Stroke::new(1.0, p.border_subtle))
                    .inner_margin(egui::Margin::same(14)),
            )
            .show_inside(ui, |ui| {
                egui::ScrollArea::vertical().show(ui, |ui| render_cell_inspector(ui, p, st));
            });
    }

    if show_inspector && compact {
        // Keep the inspector accessible when the project sidebar occupies
        // too much space to split the map into two columns.
        let bounds = ui.available_rect_before_wrap();
        egui::Window::new("网格详情")
            .title_bar(false)
            .resizable(false)
            .default_pos(Pos2::new(bounds.right() - 304.0, bounds.top() + 100.0))
            .constrain_to(bounds)
            .show(ui.ctx(), |ui| {
                ui.set_width(270.0);
                egui::ScrollArea::vertical()
                    .max_height((bounds.height() - 200.0).max(160.0))
                    .show(ui, |ui| render_cell_inspector(ui, p, st));
            });
    }

    // Main full-bleed GPU canvas
    let avail = ui.available_rect_before_wrap();
    let (rect, response) = ui.allocate_exact_size(avail.size(), Sense::click_and_drag());

    // Handle pan & cursor-centered zoom
    if response.dragged() {
        st.pan += response.drag_delta();
    }
    if response.hovered() {
        let scroll = ui.input(|i| i.smooth_scroll_delta.y);
        if scroll.abs() > 0.01 {
            let factor = (1.0 + scroll * 0.0022).clamp(0.75, 1.35);
            let old_zoom = st.zoom;
            let new_zoom = (old_zoom * factor).clamp(0.35, 40.0);
            if let Some(pointer) = ui.input(|i| i.pointer.hover_pos()) {
                let c = rect.center();
                let rel = pointer - c - st.pan;
                st.pan += rel * (1.0 - new_zoom / old_zoom);
            }
            st.zoom = new_zoom;
        }
    }

    let mesh_ref = st.mesh.as_ref().unwrap();
    let mut xform = CanvasTransform::new(rect, mesh_ref.bbox, st.zoom, st.pan);
    if std::mem::take(&mut st.center_selection) {
        if let Some(cell) = st.selected_cell {
            let mut bounds = Rect::NOTHING;
            for &index in &mesh_ref.cell_polys[cell] {
                let [x, y] = mesh_ref.face_points[index];
                bounds.extend_with(xform.world_to_screen(x, y));
            }
            let target = if compact { rect.center() - Vec2::new(144.0, 0.0) } else { rect.center() };
            st.pan += target - bounds.center();
            xform.pan = st.pan;
        }
    }

    // Paint canvas void
    let painter = ui.painter_at(rect);
    painter.rect_filled(rect, CornerRadius::ZERO, p.canvas_bg);

    // Subtle background dot/grid reference
    paint_subtle_grid(&painter, rect, p);

    // Value range for current field (falls back to cell-area shading on raw `.gNN.hdf` without bed elev)
    let use_area_mode = st.field == Field2D::BedElevation && !mesh_ref.has_bed_elev;
    let (vmin, vmax, legend_title) = if use_area_mode {
        (
            mesh_ref.min_area.max(f32::MIN_POSITIVE).log10(),
            mesh_ref.max_area.log10(),
            "网格面积",
        )
    } else {
        match st.field {
            Field2D::Depth => (0.0f32, mesh_ref.max_depth, "水深"),
            Field2D::WaterSurface => (
                mesh_ref.min_wse,
                mesh_ref.max_wse,
                "水位",
            ),
            Field2D::BedElevation => (
                mesh_ref.min_elev,
                mesh_ref.max_elev,
                "地形高程",
            ),
        }
    };
    let length = mesh_ref.units.length();
    let unit = if use_area_mode { mesh_ref.units.area() } else { length };
    let legend_title = format!("{legend_title} ({unit})");
    let inv_span = 1.0 / (vmax - vmin).max(1e-6);

    // Single batched GPU Mesh for all 2D cells (blazingly fast!)
    let mut gpu_mesh = Mesh::default();
    gpu_mesh.vertices.reserve(mesh_ref.n_cells * 5);
    gpu_mesh.indices.reserve(mesh_ref.n_cells * 9);

    let frame = st.frame.min(mesh_ref.n_frames.saturating_sub(1));
    let mut wire_shapes: Vec<Shape> = if st.show_wireframe {
        Vec::with_capacity(mesh_ref.n_cells)
    } else {
        Vec::new()
    };

    let elev_span = (mesh_ref.max_elev - mesh_ref.min_elev).max(1e-4);
    st.hovered_cell = None;
    for c in 0..mesh_ref.n_cells {
        let poly = &mesh_ref.cell_polys[c];
        if poly.len() < 3 {
            continue;
        }
        let dry_shaded = || -> Color32 {
            if mesh_ref.has_bed_elev {
                let z = mesh_ref.bed(frame, c).unwrap_or(mesh_ref.min_elev);
                let t = ((z - mesh_ref.min_elev) / elev_span).clamp(0.0, 1.0);
                let base = p.dry_cell;
                let lift = (t * 26.0) as u8;
                Color32::from_rgb(
                    base.r().saturating_add(lift),
                    base.g().saturating_add(lift),
                    base.b().saturating_add(lift / 2),
                )
            } else {
                p.dry_cell
            }
        };
        let color = if use_area_mode {
            let a = mesh_ref.cell_area[c].max(f32::MIN_POSITIVE);
            let t = 1.0 - ((a.log10() - vmin) * inv_span).clamp(0.0, 1.0);
            st.colormap.sample(t)
        } else {
            match st.field {
                Field2D::Depth => {
                    match mesh_ref.cell_depth(frame, c) {
                        Some(depth) if depth > 0.0 => st.colormap.sample((depth - vmin) * inv_span),
                        Some(_) => dry_shaded(),
                        None => p.input_bg,
                    }
                }
                Field2D::WaterSurface => {
                    match (mesh_ref.cell_wse(frame, c), mesh_ref.cell_depth(frame, c)) {
                        (_, Some(0.0)) => dry_shaded(),
                        (Some(ws), _) => st.colormap.sample((ws - vmin) * inv_span),
                        _ => p.input_bg,
                    }
                }
                Field2D::BedElevation => {
                    if let Some(z) = mesh_ref.bed(frame, c) {
                        st.colormap.sample((z - vmin) * inv_span)
                    } else {
                        p.dry_cell
                    }
                }
            }
        };

        let base_idx = gpu_mesh.vertices.len() as u32;
        let mut screen_pts = Vec::with_capacity(poly.len());
        let mut bounds = Rect::NOTHING;
        for &fp_idx in poly {
            let pt = mesh_ref.face_points[fp_idx];
            let sp = xform.world_to_screen(pt[0], pt[1]);
            bounds.extend_with(sp);
            screen_pts.push(sp);
        }
        if !rect.intersects(bounds) {
            continue;
        }

        if let Some(pos) = response.hover_pos() {
            if bounds.contains(pos) && contains_point(&screen_pts, pos) {
                st.hovered_cell = Some(c);
            }
        }
        for &sp in &screen_pts {
            gpu_mesh.vertices.push(Vertex {
                pos: sp,
                uv: Pos2::ZERO,
                color,
            });
        }
        let triangles = &mesh_ref.cell_triangles[c];
        if triangles.is_empty() {
            for k in 1..(screen_pts.len() as u32 - 1) {
                gpu_mesh.indices.extend([base_idx, base_idx + k, base_idx + k + 1]);
            }
        } else {
            gpu_mesh.indices.extend(triangles.iter().map(|i| base_idx + i));
        }

        if st.show_wireframe {
            wire_shapes.push(Shape::closed_line(
                screen_pts,
                Stroke::new(0.6, p.mesh_wire),
            ));
        }
    }

    painter.add(Shape::mesh(gpu_mesh));
    if !wire_shapes.is_empty() {
        painter.extend(wire_shapes);
    }

    // Minimalist GIS North Arrow & Dynamic Scale Bar (bottom-right)
    if rect.width() > 600.0 {
        let mut scale_area = rect;
        if mesh_ref.n_frames > 1 { scale_area.max.y -= 62.0; }
        paint_gis_scale_and_north(&painter, scale_area, xform.scale, length, p);
    }

    if let Some(hit) = st.hovered_cell {
        highlight_cell(&painter, mesh_ref, &xform, hit, Stroke::new(1.5, p.text_primary));
        if response.clicked() {
            st.selected_cell = Some(hit);
            st.cell_query.clear();
            st.invalid_cell = false;
        }
        response.on_hover_ui_at_pointer(|ui| {
            ui.strong(format!("网格 {}", hit + 1));
            let area = mesh_ref.cell_area[hit];
            if area.is_finite() && area > 0.0 {
                ui.label(format!("面积  {} {}", area_value(area), mesh_ref.units.area()));
            }
            if let Some(z) = mesh_ref.bed_elevation(frame, hit) {
                let bed = elevation_text(Some(z), mesh_ref.cell_depth(frame, hit), length);
                ui.label(format!("最低地面高程  {bed}"));
            }
            if mesh_ref.has_moving_bed() {
                ui.label(bed_change_text(mesh_ref.cell_bed_change(frame, hit), mesh_ref.units));
            }
            if mesh_ref.n_frames > 0 {
                if mesh_ref.has_bed_elev {
                    ui.label(format!("水深  {}", depth_text(mesh_ref.cell_depth(frame, hit), length)));
                }
                ui.label(format!("水位  {}", water_level_text(mesh_ref, frame, hit)));
            }
        });
    } else if response.clicked() {
        st.selected_cell = None;
    }
    if let Some(sel) = st.selected_cell {
        highlight_cell(&painter, mesh_ref, &xform, sel, Stroke::new(2.2, p.accent));
    }

    let mut want_reset_view = false;
    // --- Floating Glass HUD: Top-Left Controls ---
    let hud_tl_pos = rect.left_top() + Vec2::new(14.0, 14.0);
    let area_name = mesh_ref.area_name.clone();
    let all_areas = mesh_ref.all_areas.clone();
    let n_cells = mesh_ref.visible_cells;
    let n_frames = mesh_ref.n_frames;
    let (wet, valid) = mesh_ref.wet_counts(frame);
    let has_bed = mesh_ref.has_bed_elev;
    let frame_stamp = mesh_ref
        .time_stamps
        .get(st.frame)
        .filter(|s| !s.is_empty())
        .cloned()
        .unwrap_or_else(|| format!("第 {} 时段", frame + 1));

    egui::Area::new(egui::Id::new("hud_2d_controls"))
        .fixed_pos(hud_tl_pos)
        .show(ui.ctx(), |ui| {
            theme::hud_frame(p, mode).show(ui, |ui| {
                ui.set_max_width((rect.width() - 184.0).max(190.0));
                ui.horizontal_wrapped(|ui| {
                    // Area selector if multiple areas exist
                    if all_areas.len() > 1 {
                        let mut cur = area_name.clone();
                        egui::ComboBox::from_id_salt("area_2d_combo")
                            .selected_text(&cur)
                            .width(120.0)
                            .show_ui(ui, |ui| {
                                for a in &all_areas {
                                    if ui.selectable_value(&mut cur, a.clone(), a).changed() {
                                        switch_area = Some(a.clone());
                                    }
                                }
                            });
                    } else {
                        ui.label(
                            RichText::new(&area_name)
                                .strong()
                                .color(p.text_primary),
                        );
                    }

                    ui.separator();

                    // Field pills
                    for f in [Field2D::Depth, Field2D::WaterSurface, Field2D::BedElevation] {
                        if (n_frames == 0 && f != Field2D::BedElevation) || (!has_bed && f == Field2D::Depth) {
                            continue;
                        }
                        let label = if f == Field2D::BedElevation && !has_bed { "面积" } else { f.label() };
                        let sel = st.field == f;
                        let btn = egui::Button::new(
                            RichText::new(label)
                                .size(12.0)
                                .color(if sel { p.accent } else { p.text_secondary }),
                        )
                        .fill(if sel { p.accent_soft } else { Color32::TRANSPARENT })
                        .stroke(if sel {
                            Stroke::new(1.0, p.accent)
                        } else {
                            Stroke::NONE
                        })
                        .corner_radius(CornerRadius::same(6));
                        if ui.add(btn).clicked() {
                            st.field = f;
                        }
                    }

                    ui.separator();

                    // Colormap picker
                    egui::ComboBox::from_id_salt("cmap_2d")
                        .selected_text(st.colormap.label())
                        .width(96.0)
                        .show_ui(ui, |ui| {
                            for cm in Colormap::ALL {
                                ui.selectable_value(&mut st.colormap, cm, cm.label());
                            }
                        });

                    if ui
                        .selectable_label(st.show_wireframe, RichText::new("网格线").size(12.0))
                        .clicked()
                    {
                        st.show_wireframe = !st.show_wireframe;
                    }

                    if ui
                        .add(
                            egui::Button::new(RichText::new("适配视图").size(12.0))
                                .corner_radius(CornerRadius::same(6)),
                        )
                        .clicked()
                    {
                        want_reset_view = true;
                    }
                });

                ui.add_space(3.0);
                let subtitle = if valid > 0 {
                    format!("淹没网格 {wet} / {valid}  ·  {:.1}%", 100.0 * wet as f64 / valid as f64)
                } else if n_frames > 0 {
                    format!("{n_cells} 个网格  ·  水深数据缺失")
                } else {
                    format!("{n_cells} 个网格  ·  仅显示几何数据")
                };
                ui.horizontal_wrapped(|ui| {
                    ui.label(RichText::new(subtitle).size(11.5).color(p.text_muted));
                    let query = ui.add(egui::TextEdit::singleline(&mut st.cell_query)
                        .hint_text("网格编号").desired_width(72.0).char_limit(10));
                    if query.changed() { st.invalid_cell = false; }
                    let submit = query.lost_focus() && ui.input(|input| input.key_pressed(egui::Key::Enter));
                    if ui.button("定位").clicked() || submit {
                        let cell = cell_by_number(&st.cell_query, &mesh_ref.cell_polys);
                        st.invalid_cell = cell.is_none();
                        if let Some(index) = cell {
                            st.selected_cell = Some(index);
                            st.center_selection = true;
                            st.playing = false;
                        }
                    }
                    if !mesh_ref.gates.is_empty() {
                        let open = st.selected_gate.is_some();
                        if ui.selectable_label(open, "闸门水情").clicked() {
                            st.selected_gate = (!open).then_some(0);
                        }
                    }
                });
                if st.invalid_cell {
                    ui.colored_label(p.danger, "请填写图中已有的网格编号");
                }
                if let Some(index) = &mut st.selected_gate {
                    let gates = &mesh_ref.gates;
                    ui.separator();
                    if gates.len() == 1 {
                        ui.strong(&gates[0].name);
                    } else {
                        egui::ComboBox::from_id_salt("gate_2d")
                            .selected_text(&gates[*index].name)
                            .width(ui.available_width().min(260.0))
                            .show_ui(ui, |ui| {
                                for (i, gate) in gates.iter().enumerate() {
                                    ui.selectable_value(index, i, &gate.name);
                                }
                            });
                    }
                    if let Some(&[flow, opening, head, tail]) = gates[*index].frames.get(frame) {
                        ui.horizontal_wrapped(|ui| {
                            ui.label(format!("开度  {}", level_text(Some(opening), length)));
                            ui.label(format!("过闸流量  {}", level_text(Some(flow), mesh_ref.units.flow())))
                                .on_hover_text("正值表示从上游流向下游，负值表示倒灌");
                        });
                        ui.horizontal_wrapped(|ui| {
                            ui.label(format!("闸前水位  {}", level_text(Some(head), length)));
                            ui.label(format!("闸后水位  {}", level_text(Some(tail), length)));
                        });
                    }
                }
            });
        });

    // --- Floating Glass HUD: Top-Right Colorbar Legend ---
    let hud_tr_pos = Pos2::new(rect.right() - 150.0, rect.top() + 14.0);
    let (lbl_top, lbl_mid, lbl_bot) = if use_area_mode {
        (
            area_value(mesh_ref.min_area),
            area_value(10.0f32.powf(0.5 * (vmin + vmax))),
            area_value(mesh_ref.max_area),
        )
    } else {
        level_ticks(vmin, vmax)
    };
    let no_wet_level = has_bed && mesh_ref.max_depth == 0.0;
    if want_reset_view {
        st.reset_view();
    }
    egui::Area::new(egui::Id::new("hud_2d_legend"))
        .fixed_pos(hud_tr_pos)
        .show(ui.ctx(), |ui| {
            theme::hud_frame(p, mode).show(ui, |ui| {
                ui.set_width(108.0);
                ui.label(
                    RichText::new(legend_title)
                        .size(11.0)
                        .strong()
                        .color(p.text_secondary),
                );
                ui.add_space(4.0);
                if (vmax - vmin).abs() < 1e-6 {
                    if st.field == Field2D::Depth {
                        ui.label(depth_text(Some(vmax), length));
                    } else if st.field == Field2D::WaterSurface && no_wet_level {
                        ui.label(if valid > 0 { "未淹没" } else { "暂无数据" });
                    } else {
                        ui.label(lbl_top);
                    }
                    return;
                }
                let bar_h = 132.0;
                let (bar_rect, _) =
                    ui.allocate_exact_size(Vec2::new(84.0, bar_h), Sense::hover());
                let bp = ui.painter();
                let grad_rect = Rect::from_min_size(bar_rect.min, Vec2::new(14.0, bar_h));
                let steps = 28;
                for i in 0..steps {
                    let t0 = 1.0 - (i as f32) / (steps as f32);
                    let t1 = 1.0 - ((i + 1) as f32) / (steps as f32);
                    let y0 = grad_rect.top() + (i as f32) * bar_h / (steps as f32);
                    let y1 = grad_rect.top() + ((i + 1) as f32) * bar_h / (steps as f32);
                    let r = Rect::from_min_max(
                        Pos2::new(grad_rect.left(), y0),
                        Pos2::new(grad_rect.right(), y1 + 0.5),
                    );
                    bp.rect_filled(r, CornerRadius::ZERO, st.colormap.sample(0.5 * (t0 + t1)));
                }
                bp.rect_stroke(
                    grad_rect,
                    CornerRadius::same(2),
                    Stroke::new(1.0, p.border),
                    egui::StrokeKind::Outside,
                );
                let font = egui::FontId::monospace(10.5);
                let tx = grad_rect.right() + 6.0;
                bp.text(
                    Pos2::new(tx, grad_rect.top()),
                    egui::Align2::LEFT_TOP,
                    lbl_top,
                    font.clone(),
                    p.text_primary,
                );
                bp.text(
                    Pos2::new(tx, grad_rect.center().y),
                    egui::Align2::LEFT_CENTER,
                    lbl_mid,
                    font.clone(),
                    p.text_secondary,
                );
                bp.text(
                    Pos2::new(tx, grad_rect.bottom()),
                    egui::Align2::LEFT_BOTTOM,
                    lbl_bot,
                    font,
                    p.text_muted,
                );
            });
        });

    // --- Floating Glass HUD: Bottom Playback Bar ---
    if n_frames > 1 {
        let bar_w = (rect.width() - 60.0).min(680.0);
        let bar_pos = Pos2::new(rect.center().x - bar_w * 0.5 - 12.0, rect.bottom() - 56.0);
        egui::Area::new(egui::Id::new("hud_2d_timeline"))
            .fixed_pos(bar_pos)
            .show(ui.ctx(), |ui| {
                theme::hud_frame(p, mode).show(ui, |ui| {
                    ui.set_width(bar_w);
                    ui.horizontal(|ui| {
                        let play_lbl = if st.playing { "暂停" } else { "播放" };
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new(play_lbl)
                                        .size(12.5)
                                        .strong()
                                        .color(if st.playing { p.warning } else { p.accent }),
                                )
                                .fill(if st.playing {
                                    p.warning_soft
                                } else {
                                    p.accent_soft
                                })
                                .corner_radius(CornerRadius::same(7)),
                            )
                            .clicked()
                        {
                            st.playing = !st.playing;
                        }

                        let max_f = n_frames - 1;
                        let mut f_idx = st.frame;
                        ui.style_mut().spacing.slider_width = (bar_w - 356.0).max(50.0);
                        if ui
                            .add(egui::Slider::new(&mut f_idx, 0..=max_f).show_value(false))
                            .changed()
                        {
                            st.frame = f_idx;
                            st.playing = false;
                        }

                        ui.label(
                            RichText::new(format!("{}/{} · {}", frame + 1, n_frames, frame_stamp))
                                .monospace()
                                .size(11.5)
                                .color(p.text_primary),
                        );

                        egui::ComboBox::from_id_salt("speed_2d")
                            .selected_text(format!("{:.0} 帧/秒", st.speed_fps))
                            .width(62.0)
                            .show_ui(ui, |ui| {
                                for sp in [2.0f32, 4.0, 8.0, 16.0, 30.0] {
                                    ui.selectable_value(&mut st.speed_fps, sp, format!("{sp:.0} 帧/秒"));
                                }
                            });
                    });
                });
            });
    }

    switch_area
}

fn cell_by_number(query: &str, polygons: &[Vec<usize>]) -> Option<usize> {
    let index = query.trim().parse::<usize>().ok()?.checked_sub(1)?;
    polygons.get(index).filter(|poly| poly.len() >= 3).map(|_| index)
}

#[test]
fn cell_numbers_preserve_gaps_in_the_mesh() {
    let cells = vec![vec![0, 1, 2], vec![], vec![2, 3, 4]];
    assert_eq!(cell_by_number(" 3 ", &cells), Some(2));
    for invalid in ["0", "2", "4", "", "-1", "1.5"] {
        assert_eq!(cell_by_number(invalid, &cells), None);
    }
}

fn render_cell_inspector(ui: &mut Ui, p: &Palette, st: &mut Flow2DState) {
    let Some(cell) = st.selected_cell else {
        return;
    };
    let Some(ref m) = st.mesh else {
        return;
    };

    ui.set_min_width(ui.available_width());
    ui.horizontal(|ui| {
        ui.strong(format!("网格 {}", cell + 1));
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            if ui.small_button("关闭").clicked() { st.selected_cell = None; }
        });
    });
    let length = m.units.length();
    let area = m.cell_area[cell];
    if area.is_finite() && area > 0.0 {
        ui.label(format!("面积  {} {}", area_value(area), m.units.area()));
    }
    if m.has_bed_elev {
        let bed = elevation_text(m.bed_elevation(st.frame, cell), m.cell_depth(st.frame, cell), length);
        ui.label(format!("最低地面高程  {bed}"));
    }
    if m.has_moving_bed() {
        ui.label(bed_change_text(m.cell_bed_change(st.frame, cell), m.units));
    }
    if m.n_frames == 0 { return; }
    let (factor, time_label) = time_axis(&m.times, m.has_time_axis);
    let at = |frame: usize| m.times[frame] * factor;
    if m.has_bed_elev {
        ui.label(format!("当前水深  {}", depth_text(m.cell_depth(st.frame, cell), length)));
        if let Some(peak) = m.peak_depth(cell) {
            let label = if peak.from_summary { "峰值水深" } else { "已输出时段最大水深" };
            ui.label(format!("{label}  {}", depth_text(Some(peak.depth), length)));
            if let Some(day) = peak.day.filter(|_| peak.depth > 0.0) {
                ui.label(format!("出现时间  {}", elapsed_label(day * 86400.0)));
            }
        }
    }
    ui.label(format!("当前水位  {}", water_level_text(m, st.frame, cell)));
    if m.n_frames < 2 { return; }
    let coincident = !m.has_moving_bed() && m.bed(0, cell) == Some(0.0)
        && (0..m.n_frames).all(|f| {
            let depth = m.cell_depth(f, cell);
            depth == m.cell_wse(f, cell) && depth != Some(0.0)
        });
    let depth_title = if coincident { "水深与水位" } else { "水深" };
    for (depth, title, color) in [(true, depth_title, p.accent), (false, "水位", p.success)] {
        if !depth && coincident { break; }
        let values: Vec<_> = (0..m.n_frames).map(|f| {
            if depth {
                m.cell_depth(f, cell)
            } else if m.cell_depth(f, cell) == Some(0.0) {
                None
            } else {
                m.cell_wse(f, cell)
            }
        }).collect();
        if values.iter().all(Option::is_none) { continue; }
        ui.add_space(10.0);
        ui.strong(format!("{title}过程线 ({length})"));
        Plot::new((&m.file_path, &m.area_name, cell, depth))
            .height(184.0).x_axis_label(time_label)
            .label_formatter(|_, point| {
                let reading = Some(point.y as f32);
                let value = if depth { depth_text(reading, length) } else { level_text(reading, length) };
                format!("{time_label}  {:.3}\n{title}  {value}", point.x)
            })
            .show(ui, |plot_ui| {
                let mut points = Vec::new();
                for (f, value) in values.iter().enumerate() {
                    if let Some(value) = value { points.push([at(f), *value as f64]); }
                    if (value.is_none() || f + 1 == values.len()) && !points.is_empty() {
                        let segment = std::mem::take(&mut points);
                        if segment.len() == 1 {
                            plot_ui.points(Points::new(segment).name(title).color(color).radius(2.5));
                        } else {
                            plot_ui.line(Line::new(segment).name(title).color(color).width(2.0));
                        }
                    }
                }
                plot_ui.vline(VLine::new(at(st.frame)).color(p.warning).width(1.2));
            });
    }
}

fn level_ticks(low: f32, high: f32) -> (String, String, String) {
    let span = high - low;
    // Keep the end points and midpoint distinguishable in almost level water.
    let precision = if span < 1e-6 { 4 } else {
        (1.0 - (span / 2.0).log10().floor()).clamp(2.0, 7.0) as usize
    };
    let half_unit = 0.5 * 10.0_f32.powi(-(precision as i32));
    let tick = |value: f32| {
        let display = if value.abs() < half_unit { 0.0 } else { value };
        format!("{display:.precision$}")
    };
    (tick(high), tick(0.5 * (low + high)), tick(low))
}

#[test]
fn legend_distinguishes_shallow_water_without_negative_zero() {
    let (top, middle, bottom) = level_ticks(0.0, 0.00004);
    assert_ne!(top, middle);
    assert_ne!(middle, bottom);
    assert_eq!(level_ticks(-0.000001, 1.0).2, "0.00");
}

fn bed_change_text(change: Option<f32>, units: Units) -> String {
    let Some(dz) = change.filter(|v| v.is_finite()) else {
        return "该时段缺少冲淤数据".into();
    };
    if dz == 0.0 { return "河床无变化".into(); }
    let direction = if dz < 0.0 { "累计冲刷" } else { "累计淤积" };
    let (value, unit, digits) = match units {
        Units::Metric if dz.abs() < 1.0 => (dz.abs() * 1000.0, "mm", 2),
        _ => (dz.abs(), units.length(), 3),
    };
    let resolution = 10.0_f32.powi(-(digits as i32));
    if value < resolution {
        format!("{direction}  小于 {resolution:.digits$} {unit}")
    } else {
        format!("{direction}  {value:.digits$} {unit}")
    }
}

#[test]
fn bed_change_distinguishes_erosion_deposition_and_missing_frames() {
    assert_eq!(bed_change_text(Some(-0.00325), Units::Metric), "累计冲刷  3.25 mm");
    assert_eq!(bed_change_text(Some(0.000002), Units::Metric), "累计淤积  小于 0.01 mm");
    assert_eq!(bed_change_text(Some(0.02), Units::Us), "累计淤积  0.020 ft");
    assert_eq!(bed_change_text(Some(-0.0), Units::Metric), "河床无变化");
    assert_eq!(bed_change_text(None, Units::Metric), "该时段缺少冲淤数据");
}

fn area_value(area: f32) -> String {
    if !area.is_finite() || area <= 0.0 { return "暂无数据".into(); }
    // Small flume cells would otherwise round to zero or twice their area.
    let precision = (2.0 - area.log10().floor()).clamp(0.0, 8.0) as usize;
    let value = format!("{area:.precision$}");
    if precision == 0 { value } else { value.trim_end_matches('0').trim_end_matches('.').into() }
}

#[test]
fn small_cells_and_subsecond_peaks_are_distinguishable() {
    assert_eq!(area_value(0.005), "0.005");
    assert_eq!(area_value(1200.0), "1200");
    assert_eq!(elapsed_label(0.0), "模拟开始时");
    assert_eq!(elapsed_label(0.2), "模拟开始后 0.2秒");
}

fn depth_text(depth: Option<f32>, unit: &str) -> String {
    match depth {
        Some(d) if d > 0.0 && d < 0.000001 => format!("小于 0.000001 {unit}"),
        Some(d) if d > 0.0 && d < 0.001 => format!("{d:.6} {unit}"),
        _ => level_text(depth, unit),
    }
}

#[test]
fn shallow_water_is_distinct_from_zero_and_missing_data() {
    assert_eq!(depth_text(Some(0.000061035), "ft"), "0.000061 ft");
    assert_eq!(depth_text(Some(0.0000001), "m"), "小于 0.000001 m");
    assert_eq!(depth_text(Some(0.0), "m"), "0.000 m");
    assert_eq!(depth_text(None, "m"), "暂无数据");
}

fn water_level_text(mesh: &Mesh2DData, frame: usize, cell: usize) -> String {
    let depth = mesh.cell_depth(frame, cell);
    if depth == Some(0.0) {
        return "未淹没".into();
    }
    elevation_text(mesh.cell_wse(frame, cell).map(f64::from), depth, mesh.units.length())
}

#[test]
fn shallow_elevations_retain_the_depth_above_a_high_bed() {
    let depth = Some(0.000061035);
    assert_eq!(elevation_text(Some(681.000061035), depth, "ft"), "681.000061 ft");
    assert_eq!(elevation_text(Some(681.0), depth, "ft"), "681.000000 ft");
    assert_eq!(elevation_text(Some(-0.0000001), depth, "m"), "0.000000 m");
    assert_eq!(elevation_text(Some(681.0), Some(0.1), "ft"), "681.000 ft");
    assert_eq!(elevation_text(None, depth, "m"), "暂无数据");
}

struct CanvasTransform {
    rect: Rect,
    cx: f64,
    cy: f64,
    scale: f64,
    pan: Vec2,
}

impl CanvasTransform {
    fn new(rect: Rect, bbox: [f64; 4], zoom: f32, pan: Vec2) -> Self {
        let dx = (bbox[2] - bbox[0]).max(1e-6);
        let dy = (bbox[3] - bbox[1]).max(1e-6);
        let pad_w = (rect.width() as f64 - 80.0).max(100.0);
        let pad_h = (rect.height() as f64 - 120.0).max(100.0);
        let base_scale = (pad_w / dx).min(pad_h / dy);
        Self {
            rect,
            cx: 0.5 * (bbox[0] + bbox[2]),
            cy: 0.5 * (bbox[1] + bbox[3]),
            scale: base_scale * (zoom as f64),
            pan,
        }
    }

    fn world_to_screen(&self, wx: f64, wy: f64) -> Pos2 {
        let c = self.rect.center();
        let sx = c.x + self.pan.x + ((wx - self.cx) * self.scale) as f32;
        let sy = c.y + self.pan.y - ((wy - self.cy) * self.scale) as f32;
        Pos2::new(sx, sy)
    }

}

fn highlight_cell(
    painter: &egui::Painter,
    m: &Mesh2DData,
    xform: &CanvasTransform,
    cell: usize,
    stroke: Stroke,
) {
    let Some(poly) = m.cell_polys.get(cell) else {
        return;
    };
    if poly.len() < 3 {
        return;
    }
    let pts: Vec<Pos2> = poly
        .iter()
        .map(|&idx| {
            let pt = m.face_points[idx];
            xform.world_to_screen(pt[0], pt[1])
        })
        .collect();
    painter.add(Shape::closed_line(pts, stroke));
}

// Test the actual polygon, including concave cells and the outside edge of the mesh.
fn contains_point(points: &[Pos2], position: Pos2) -> bool {
    let mut inside = false;
    let mut a = points[points.len() - 1];
    for &b in points {
        if (a.y > position.y) != (b.y > position.y) {
            let crossing = a.x + (position.y - a.y) * (b.x - a.x) / (b.y - a.y);
            if position.x < crossing { inside = !inside; }
        }
        a = b;
    }
    inside
}

#[test]
fn rejects_points_inside_the_bounds_but_outside_the_cell() {
    use egui::pos2;
    let cell = [pos2(0.,0.), pos2(4.,0.), pos2(4.,1.), pos2(1.,1.), pos2(1.,4.), pos2(0.,4.)];
    assert!(contains_point(&cell, pos2(0.5, 3.)));
    assert!(!contains_point(&cell, pos2(1.1, 1.1)));
}

fn paint_subtle_grid(painter: &egui::Painter, rect: Rect, p: &Palette) {
    let step = 48.0;
    let stroke = Stroke::new(0.5, p.border_subtle.linear_multiply(0.45));
    let mut x = (rect.left() / step).ceil() * step;
    while x < rect.right() {
        painter.line_segment([Pos2::new(x, rect.top()), Pos2::new(x, rect.bottom())], stroke);
        x += step;
    }
    let mut y = (rect.top() / step).ceil() * step;
    while y < rect.bottom() {
        painter.line_segment([Pos2::new(rect.left(), y), Pos2::new(rect.right(), y)], stroke);
        y += step;
    }
}

fn paint_gis_scale_and_north(painter: &egui::Painter, rect: Rect, scale_px_per_unit: f64, unit: &str, p: &Palette) {
    if scale_px_per_unit <= 1e-9 || rect.width() < 260.0 {
        return;
    }
    // Crisp dynamic scale bar (~90-140 px)
    let target_world = 110.0 / scale_px_per_unit;
    let pow10 = 10.0f64.powf(target_world.log10().floor());
    let nice_world = if target_world / pow10 >= 5.0 {
        5.0 * pow10
    } else if target_world / pow10 >= 2.0 {
        2.0 * pow10
    } else {
        pow10
    };
    let bar_px = (nice_world * scale_px_per_unit) as f32;
    let x1 = rect.right() - 18.0;
    let x0 = (x1 - bar_px).max(rect.left() + 20.0);
    let y = rect.bottom() - 20.0;
    let st = Stroke::new(1.5, p.text_muted);
    painter.line_segment([Pos2::new(x0, y), Pos2::new(x1, y)], st);
    painter.line_segment([Pos2::new(x0, y - 5.0), Pos2::new(x0, y + 1.0)], st);
    painter.line_segment([Pos2::new(x1, y - 5.0), Pos2::new(x1, y + 1.0)], st);
    let decimals = (-nice_world.log10().floor()).max(0.0) as usize;
    let lbl = format!("{nice_world:.decimals$}");
    painter.text(
        Pos2::new(0.5 * (x0 + x1), y - 6.0),
        egui::Align2::CENTER_BOTTOM,
        format!("{lbl} {unit}"),
        egui::FontId::monospace(10.5),
        p.text_muted,
    );

    // Subtle North pointer above scale bar
    let nx = x1 - 12.0;
    let ny = y - 34.0;
    let tip = Pos2::new(nx, ny - 10.0);
    let left = Pos2::new(nx - 5.0, ny + 5.0);
    let right = Pos2::new(nx + 5.0, ny + 5.0);
    let mid = Pos2::new(nx, ny + 1.0);
    painter.add(Shape::convex_polygon(
        vec![tip, right, mid],
        p.accent.linear_multiply(0.85),
        Stroke::NONE,
    ));
    painter.add(Shape::convex_polygon(
        vec![tip, mid, left],
        p.text_muted.linear_multiply(0.65),
        Stroke::NONE,
    ));
    painter.text(
        Pos2::new(nx, ny - 13.0),
        egui::Align2::CENTER_BOTTOM,
        "N",
        egui::FontId::monospace(10.0),
        p.text_secondary,
    );
}
