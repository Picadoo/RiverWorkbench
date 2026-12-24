//! Precision Hydro-Minimalism Design System for HEC-RAS 7.0.2.
//! Curated Obsidian Dark & Porcelain Light themes, CJK+Latin typography,
//! custom vector preview artwork, and smooth scientific colormaps.

use egui::{
    Color32, Context, CornerRadius, FontData, FontDefinitions, FontFamily, Margin, Painter, Pos2,
    Rect, RichText, Shadow, Shape, Stroke, Style, TextStyle, Ui, Visuals,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThemeMode {
    Dark,
    Light,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Colormap {
    HydroBlue,
    Turbo,
    Viridis,
    Magma,
}

impl Colormap {
    pub const ALL: [Colormap; 4] = [
        Colormap::HydroBlue,
        Colormap::Turbo,
        Colormap::Viridis,
        Colormap::Magma,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Colormap::HydroBlue => "水蓝",
            Colormap::Turbo => "光谱",
            Colormap::Viridis => "青绿",
            Colormap::Magma => "熔岩",
        }
    }

    /// Sample normalized t in [0.0, 1.0] into a crisp RGB color.
    pub fn sample(self, t: f32) -> Color32 {
        let t = t.clamp(0.0, 1.0);
        let stops: &[(f32, [u8; 3])] = match self {
            Colormap::HydroBlue => &[
                (0.00, [13, 35, 68]),
                (0.22, [16, 78, 139]),
                (0.48, [14, 144, 210]),
                (0.74, [56, 196, 250]),
                (0.90, [147, 232, 253]),
                (1.00, [224, 249, 255]),
            ],
            Colormap::Turbo => &[
                (0.00, [48, 18, 59]),
                (0.18, [65, 96, 217]),
                (0.38, [31, 186, 212]),
                (0.56, [120, 234, 108]),
                (0.75, [249, 193, 45]),
                (0.90, [239, 91, 29]),
                (1.00, [138, 16, 22]),
            ],
            Colormap::Viridis => &[
                (0.00, [68, 1, 84]),
                (0.25, [59, 82, 139]),
                (0.50, [33, 145, 140]),
                (0.75, [94, 201, 98]),
                (1.00, [253, 231, 37]),
            ],
            Colormap::Magma => &[
                (0.00, [12, 10, 32]),
                (0.25, [86, 20, 118]),
                (0.52, [182, 54, 121]),
                (0.78, [247, 135, 95]),
                (1.00, [252, 253, 191]),
            ],
        };
        for w in stops.windows(2) {
            let (t0, c0) = w[0];
            let (t1, c1) = w[1];
            if t <= t1 {
                let f = ((t - t0) / (t1 - t0).max(1e-6)).clamp(0.0, 1.0);
                let lerp = |a: u8, b: u8| (a as f32 + (b as f32 - a as f32) * f).round() as u8;
                return Color32::from_rgb(lerp(c0[0], c1[0]), lerp(c0[1], c1[1]), lerp(c0[2], c1[2]));
            }
        }
        let last = stops.last().unwrap().1;
        Color32::from_rgb(last[0], last[1], last[2])
    }
}

#[derive(Debug, Clone, Copy)]
pub struct Palette {
    pub canvas_bg: Color32,
    pub sidebar_bg: Color32,
    pub header_bg: Color32,
    pub card_bg: Color32,
    pub card_hover: Color32,
    pub input_bg: Color32,
    pub border: Color32,
    pub border_subtle: Color32,
    pub text_primary: Color32,
    pub text_secondary: Color32,
    pub text_muted: Color32,
    pub accent: Color32,
    pub accent_soft: Color32,
    pub success: Color32,
    pub success_soft: Color32,
    pub warning: Color32,
    pub warning_soft: Color32,
    pub danger: Color32,
    pub dry_cell: Color32,
    pub mesh_wire: Color32,
    pub water_fill: Color32,
    pub earth_fill: Color32,
    pub earth_stroke: Color32,
}

impl Palette {
    pub fn for_mode(mode: ThemeMode) -> Self {
        match mode {
            ThemeMode::Dark => Self {
                canvas_bg: Color32::from_rgb(9, 13, 22),
                sidebar_bg: Color32::from_rgb(13, 18, 29),
                header_bg: Color32::from_rgb(12, 17, 27),
                card_bg: Color32::from_rgb(19, 25, 39),
                card_hover: Color32::from_rgb(26, 34, 53),
                input_bg: Color32::from_rgb(12, 17, 27),
                border: Color32::from_rgb(40, 52, 76),
                border_subtle: Color32::from_rgb(28, 37, 56),
                text_primary: Color32::from_rgb(240, 244, 251),
                text_secondary: Color32::from_rgb(154, 170, 198),
                text_muted: Color32::from_rgb(98, 114, 142),
                accent: Color32::from_rgb(56, 189, 248),
                accent_soft: Color32::from_rgba_unmultiplied(56, 189, 248, 26),
                success: Color32::from_rgb(52, 211, 153),
                success_soft: Color32::from_rgba_unmultiplied(52, 211, 153, 26),
                warning: Color32::from_rgb(251, 191, 36),
                warning_soft: Color32::from_rgba_unmultiplied(251, 191, 36, 26),
                danger: Color32::from_rgb(251, 113, 133),
                dry_cell: Color32::from_rgb(25, 32, 46),
                mesh_wire: Color32::from_rgba_unmultiplied(148, 163, 184, 34),
                water_fill: Color32::from_rgba_unmultiplied(14, 165, 233, 72),
                earth_fill: Color32::from_rgba_unmultiplied(120, 113, 108, 78),
                earth_stroke: Color32::from_rgb(168, 162, 158),
            },
            ThemeMode::Light => Self {
                canvas_bg: Color32::from_rgb(244, 247, 252),
                sidebar_bg: Color32::from_rgb(255, 255, 255),
                header_bg: Color32::from_rgb(255, 255, 255),
                card_bg: Color32::from_rgb(255, 255, 255),
                card_hover: Color32::from_rgb(241, 245, 252),
                input_bg: Color32::from_rgb(248, 250, 253),
                border: Color32::from_rgb(214, 222, 236),
                border_subtle: Color32::from_rgb(230, 236, 246),
                text_primary: Color32::from_rgb(15, 23, 42),
                text_secondary: Color32::from_rgb(71, 85, 105),
                text_muted: Color32::from_rgb(86, 101, 124),
                accent: Color32::from_rgb(2, 103, 158),
                accent_soft: Color32::from_rgba_unmultiplied(2, 132, 199, 20),
                success: Color32::from_rgb(3, 112, 79),
                success_soft: Color32::from_rgba_unmultiplied(5, 150, 105, 20),
                warning: Color32::from_rgb(155, 77, 0),
                warning_soft: Color32::from_rgba_unmultiplied(217, 119, 6, 20),
                danger: Color32::from_rgb(225, 29, 72),
                dry_cell: Color32::from_rgb(226, 232, 240),
                mesh_wire: Color32::from_rgba_unmultiplied(71, 85, 105, 42),
                water_fill: Color32::from_rgba_unmultiplied(2, 132, 199, 54),
                earth_fill: Color32::from_rgba_unmultiplied(146, 133, 118, 64),
                earth_stroke: Color32::from_rgb(120, 113, 108),
            },
        }
    }
}

/// Install crisp Windows CJK + Latin + Monospace fonts.
pub fn configure_fonts(ctx: &Context) {
    let mut fonts = FontDefinitions::default();

    let cjk_candidates = [
        r"C:\Windows\Fonts\msyh.ttc",
        r"C:\Windows\Fonts\msyh.ttf",
        r"C:\Windows\Fonts\simhei.ttf",
    ];
    for path in cjk_candidates {
        if let Ok(bytes) = std::fs::read(path) {
            fonts
                .font_data
                .insert("cjk_sans".to_owned(), FontData::from_owned(bytes).into());
            if let Some(fam) = fonts.families.get_mut(&FontFamily::Proportional) {
                fam.insert(0, "cjk_sans".to_owned());
            }
            if let Some(fam) = fonts.families.get_mut(&FontFamily::Monospace) {
                fam.push("cjk_sans".to_owned());
            }
            break;
        }
    }

    let mono_candidates = [
        r"C:\Windows\Fonts\CascadiaMono.ttf",
        r"C:\Windows\Fonts\consola.ttf",
    ];
    for path in mono_candidates {
        if let Ok(bytes) = std::fs::read(path) {
            fonts
                .font_data
                .insert("win_mono".to_owned(), FontData::from_owned(bytes).into());
            if let Some(fam) = fonts.families.get_mut(&FontFamily::Monospace) {
                fam.insert(0, "win_mono".to_owned());
            }
            break;
        }
    }

    ctx.set_fonts(fonts);
}

/// Apply curated minimalist visual styling.
pub fn apply_theme(ctx: &Context, mode: ThemeMode) -> Palette {
    let p = Palette::for_mode(mode);
    let mut style = Style::default();
    let mut visuals = match mode {
        ThemeMode::Dark => Visuals::dark(),
        ThemeMode::Light => Visuals::light(),
    };

    visuals.panel_fill = p.canvas_bg;
    visuals.window_fill = p.card_bg;
    visuals.faint_bg_color = p.sidebar_bg;
    visuals.extreme_bg_color = p.input_bg;
    visuals.code_bg_color = p.input_bg;
    visuals.override_text_color = Some(p.text_primary);
    visuals.hyperlink_color = p.accent;
    visuals.selection.bg_fill = p.accent_soft;
    visuals.selection.stroke = Stroke::new(1.0, p.accent);

    visuals.widgets.noninteractive.bg_fill = p.card_bg;
    visuals.widgets.noninteractive.weak_bg_fill = p.sidebar_bg;
    visuals.widgets.noninteractive.bg_stroke = Stroke::new(1.0, p.border_subtle);
    visuals.widgets.noninteractive.fg_stroke = Stroke::new(1.0, p.text_secondary);
    visuals.widgets.noninteractive.corner_radius = CornerRadius::same(8);

    visuals.widgets.inactive.bg_fill = p.card_bg;
    visuals.widgets.inactive.weak_bg_fill = p.card_bg;
    visuals.widgets.inactive.bg_stroke = Stroke::new(1.0, p.border);
    visuals.widgets.inactive.fg_stroke = Stroke::new(1.0, p.text_primary);
    visuals.widgets.inactive.corner_radius = CornerRadius::same(8);

    visuals.widgets.hovered.bg_fill = p.card_hover;
    visuals.widgets.hovered.weak_bg_fill = p.card_hover;
    visuals.widgets.hovered.bg_stroke = Stroke::new(1.0, p.accent);
    visuals.widgets.hovered.fg_stroke = Stroke::new(1.0, p.text_primary);
    visuals.widgets.hovered.corner_radius = CornerRadius::same(8);
    visuals.widgets.hovered.expansion = 0.0;

    visuals.widgets.active.bg_fill = p.accent_soft;
    visuals.widgets.active.weak_bg_fill = p.accent_soft;
    visuals.widgets.active.bg_stroke = Stroke::new(1.2, p.accent);
    visuals.widgets.active.fg_stroke = Stroke::new(1.0, p.text_primary);
    visuals.widgets.active.corner_radius = CornerRadius::same(8);
    visuals.widgets.active.expansion = 0.0;

    visuals.window_corner_radius = CornerRadius::same(12);
    visuals.window_stroke = Stroke::new(1.0, p.border);
    visuals.window_shadow = Shadow {
        offset: [0, 8],
        blur: 24,
        spread: 0,
        color: Color32::from_black_alpha(if mode == ThemeMode::Dark { 96 } else { 22 }),
    };
    visuals.popup_shadow = visuals.window_shadow;

    style.visuals = visuals;
    style.spacing.item_spacing = egui::vec2(10.0, 8.0);
    style.spacing.button_padding = egui::vec2(12.0, 6.0);
    style.spacing.window_margin = Margin::same(14);
    style.spacing.scroll.bar_width = 6.0;
    style.spacing.scroll.bar_inner_margin = 3.0;
    style.spacing.slider_width = 160.0;

    style.text_styles.insert(
        TextStyle::Heading,
        egui::FontId::new(18.0, FontFamily::Proportional),
    );
    style.text_styles.insert(
        TextStyle::Body,
        egui::FontId::new(13.5, FontFamily::Proportional),
    );
    style.text_styles.insert(
        TextStyle::Button,
        egui::FontId::new(13.0, FontFamily::Proportional),
    );
    style.text_styles.insert(
        TextStyle::Small,
        egui::FontId::new(11.5, FontFamily::Proportional),
    );
    style.text_styles.insert(
        TextStyle::Monospace,
        egui::FontId::new(12.5, FontFamily::Monospace),
    );

    ctx.set_style(style);
    p
}

/// Clean elevated card container.
pub fn card_frame(p: &Palette) -> egui::Frame {
    egui::Frame::new()
        .fill(p.card_bg)
        .stroke(Stroke::new(1.0, p.border_subtle))
        .corner_radius(CornerRadius::same(12))
        .inner_margin(Margin::same(16))
}

/// Compact floating HUD card for map/canvas overlays.
pub fn hud_frame(p: &Palette, mode: ThemeMode) -> egui::Frame {
    let bg = match mode {
        ThemeMode::Dark => Color32::from_rgba_unmultiplied(13, 19, 31, 236),
        ThemeMode::Light => Color32::from_rgba_unmultiplied(255, 255, 255, 240),
    };
    egui::Frame::new()
        .fill(bg)
        .stroke(Stroke::new(1.0, p.border))
        .corner_radius(CornerRadius::same(10))
        .inner_margin(Margin::symmetric(12, 8))
}

/// Subtle tinted status pill.
pub fn pill(ui: &mut Ui, text: &str, fg: Color32, bg: Color32) {
    egui::Frame::new()
        .fill(bg)
        .corner_radius(CornerRadius::same(6))
        .inner_margin(Margin::symmetric(8, 2))
        .show(ui, |ui| {
            ui.label(RichText::new(text).color(fg).size(11.5).strong());
        });
}

/// Responsive minimalist KPI metric block.
pub fn kpi_card(
    ui: &mut Ui,
    p: &Palette,
    label: &str,
    value: &str,
    subtitle: &str,
    accent: Color32,
) {
    let val_size = if value.len() > 10 {
        17.5
    } else if value.len() > 7 {
        20.0
    } else {
        23.5
    };
    card_frame(p).show(ui, |ui| {
        ui.set_min_width(ui.available_width());
        ui.label(RichText::new(label).color(p.text_secondary).size(12.0));
        ui.add_space(4.0);
        ui.add(
            egui::Label::new(
                RichText::new(value)
                    .color(accent)
                    .size(val_size)
                    .strong()
                    .monospace(),
            )
            .truncate(),
        );
        ui.add_space(2.0);
        ui.add(egui::Label::new(RichText::new(subtitle).color(p.text_muted).size(11.5)).truncate());
    });
}

/// Subtle, refined flowing contour lines behind the Home hero card.
pub fn paint_hero_contours(painter: &Painter, rect: Rect, p: &Palette) {
    let clipped = painter.with_clip_rect(rect);
    for wave in 0..4 {
        let mut pts = Vec::with_capacity(48);
        let phase = (wave as f32) * 0.95;
        let y_base = rect.bottom() - 18.0 - (wave as f32) * 14.0;
        let amp = 8.0 + (wave as f32) * 3.5;
        for i in 0..48 {
            let u = (i as f32) / 47.0;
            let x = rect.left() + rect.width() * (0.34 + 0.68 * u);
            let y = y_base
                + (u * 5.2 + phase).sin() * amp
                + (u * 10.5 - phase * 0.6).cos() * (amp * 0.35);
            pts.push(Pos2::new(x, y));
        }
        let alpha = (34u8).saturating_sub((wave as u8) * 6);
        let col = Color32::from_rgba_unmultiplied(p.accent.r(), p.accent.g(), p.accent.b(), alpha);
        clipped.add(Shape::line(pts, Stroke::new(1.4, col)));
    }
}

/// Crisp custom vector miniature preview rendered inside each project card so users
/// immediately visualize what 2D flood maps, 1D cross-sections, hydrographs, and sediment budgets are.
pub fn paint_module_thumbnail(painter: &Painter, rect: Rect, kind: &str, p: &Palette) {
    painter.rect_filled(rect, CornerRadius::same(9), p.input_bg);
    painter.rect_stroke(
        rect,
        CornerRadius::same(9),
        Stroke::new(1.0, p.border_subtle),
        egui::StrokeKind::Inside,
    );

    let r = rect.shrink(7.0);
    let cp = painter.with_clip_rect(rect.shrink(2.0));

    match kind {
        "2d" => {
            // Miniature 2D river channel + glowing flood contour
            let river_outer = vec![
                Pos2::new(r.left(), r.bottom() - 4.0),
                Pos2::new(r.left() + r.width() * 0.32, r.center().y + 2.0),
                Pos2::new(r.left() + r.width() * 0.64, r.center().y - 5.0),
                Pos2::new(r.right(), r.top() + 5.0),
            ];
            cp.add(Shape::line(
                river_outer.clone(),
                Stroke::new(14.0, Color32::from_rgba_unmultiplied(p.accent.r(), p.accent.g(), p.accent.b(), 36)),
            ));
            cp.add(Shape::line(
                river_outer.clone(),
                Stroke::new(6.5, Color32::from_rgba_unmultiplied(p.accent.r(), p.accent.g(), p.accent.b(), 95)),
            ));
            cp.add(Shape::line(river_outer, Stroke::new(2.0, p.accent)));
        }
        "1d" => {
            // Iconic HEC-RAS river cross-section with filled blue water & valley bed!
            let water_y = r.top() + r.height() * 0.42;
            let bed = vec![
                Pos2::new(r.left(), r.top() + 4.0),
                Pos2::new(r.left() + r.width() * 0.24, water_y + 4.0),
                Pos2::new(r.left() + r.width() * 0.40, r.bottom() - 2.0),
                Pos2::new(r.left() + r.width() * 0.60, r.bottom() - 2.0),
                Pos2::new(r.left() + r.width() * 0.76, water_y + 3.0),
                Pos2::new(r.right(), r.top() + 6.0),
            ];
            let water_poly = vec![
                Pos2::new(r.left() + r.width() * 0.21, water_y),
                Pos2::new(r.left() + r.width() * 0.79, water_y),
                Pos2::new(r.left() + r.width() * 0.76, water_y + 3.0),
                Pos2::new(r.left() + r.width() * 0.60, r.bottom() - 2.0),
                Pos2::new(r.left() + r.width() * 0.40, r.bottom() - 2.0),
                Pos2::new(r.left() + r.width() * 0.24, water_y + 4.0),
            ];
            cp.add(Shape::convex_polygon(
                water_poly,
                Color32::from_rgba_unmultiplied(p.accent.r(), p.accent.g(), p.accent.b(), 90),
                Stroke::NONE,
            ));
            cp.line_segment(
                [
                    Pos2::new(r.left() + r.width() * 0.20, water_y),
                    Pos2::new(r.left() + r.width() * 0.80, water_y),
                ],
                Stroke::new(1.8, p.accent),
            );
            cp.add(Shape::line(bed, Stroke::new(2.0, p.success)));
        }
        "dss" => {
            // Smooth flood hydrograph wave + peak dot
            let mut pts = Vec::with_capacity(20);
            for i in 0..20 {
                let u = (i as f32) / 19.0;
                let bell = (-((u - 0.42) / 0.24).powi(2)).exp();
                let x = r.left() + r.width() * u;
                let y = r.bottom() - 3.0 - bell * (r.height() - 8.0);
                pts.push(Pos2::new(x, y));
            }
            let peak = pts[8];
            cp.add(Shape::line(pts, Stroke::new(2.2, p.warning)));
            cp.circle_filled(peak, 3.0, p.warning);
        }
        _ => {
            // SIAM aggradation / degradation mini bar chart
            let mid_y = r.center().y;
            cp.line_segment(
                [Pos2::new(r.left(), mid_y), Pos2::new(r.right(), mid_y)],
                Stroke::new(1.0, p.border),
            );
            let bars: &[(f32, f32)] = &[(0.12, -0.75), (0.34, -0.92), (0.56, 0.25), (0.78, 0.68)];
            let bw = r.width() * 0.14;
            for &(u, h) in bars {
                let x = r.left() + r.width() * u;
                let dy = h * (r.height() * 0.44);
                let br = if dy >= 0.0 {
                    Rect::from_min_max(Pos2::new(x, mid_y - dy), Pos2::new(x + bw, mid_y))
                } else {
                    Rect::from_min_max(Pos2::new(x, mid_y), Pos2::new(x + bw, mid_y - dy))
                };
                let col = if dy >= 0.0 { p.warning } else { p.accent };
                cp.rect_filled(br, CornerRadius::same(2), col);
            }
        }
    }
}
