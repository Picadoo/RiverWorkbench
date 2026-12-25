//! Pure-Rust dynamic FFI loader for `dist_reconstructed/HEC-RAS/7.0.2/bin64/hdf5.dll`
//! (HDF5 1.10.x). Reads 2D unstructured meshes + WSE time series, 1D steady profiles,
//! and 1D unsteady time series with zero Python overhead.

use libloading::Library;
use std::ffi::{c_char, c_int, c_uint, c_void, CStr, CString};
use std::path::Path;
use std::time::Instant;

type HidT = i64;
type HerrT = c_int;
type HsizeT = u64;
type SsizeT = i64;

const H5F_ACC_RDONLY: c_uint = 0;
const H5P_DEFAULT: HidT = 0;
const H5S_ALL: HidT = 0;
const H5T_INTEGER: c_int = 0;
const H5T_FLOAT: c_int = 1;
const H5T_STRING: c_int = 3;
const H5T_COMPOUND: c_int = 6;
const H5T_DIR_ASCEND: c_int = 0;
const H5T_SGN_NONE: c_int = 0;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Units {
    Metric,
    Us,
    Unknown,
}

impl Units {
    fn from_name(name: &str) -> Self {
        match name.trim_matches(['\0', ' ', '\t']).to_ascii_lowercase().as_str() {
            "si units" | "si" | "metric" | "metric units" => Self::Metric,
            "us customary" | "us customary units" | "english units" | "english" | "us" => Self::Us,
            _ => Self::Unknown,
        }
    }

    fn with_project_fallback(self, path: &Path) -> Self {
        if self != Self::Unknown { return self; }
        let mut deck = path.with_extension("");
        if deck.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("tmp")) {
            deck = deck.with_extension("");
        }
        let Some(ext) = deck.extension().and_then(|ext| ext.to_str()) else { return self };
        if ext.len() != 3 || !ext.starts_with(['p', 'P', 'g', 'G']) || !ext[1..].bytes().all(|b| b.is_ascii_digit()) {
            return self;
        }
        let Ok(bytes) = std::fs::read(deck.with_extension("prj")) else { return self };
        let mut result = Self::Unknown;
        for line in String::from_utf8_lossy(&bytes).lines() {
            let units = Self::from_name(line);
            if units == Self::Unknown { continue; }
            if result != Self::Unknown && result != units { return Self::Unknown; }
            result = units;
        }
        result
    }

    pub fn length(self) -> &'static str {
        match self { Self::Metric => "m", Self::Us => "ft", Self::Unknown => "单位未知" }
    }

    pub fn area(self) -> &'static str {
        match self { Self::Metric => "m²", Self::Us => "ft²", Self::Unknown => "单位未知" }
    }

    pub fn flow(self) -> &'static str {
        match self { Self::Metric => "m³/s", Self::Us => "ft³/s", Self::Unknown => "单位未知" }
    }
}

pub fn valid_level(value: f32) -> bool {
    value.is_finite() && value.abs() < 1e20
}

pub fn level_text(value: Option<f32>, unit: &str) -> String {
    elevation_text(value.map(f64::from), None, unit)
}

pub fn elevation_text(level: Option<f64>, depth: Option<f32>, unit: &str) -> String {
    let Some(value) = level.filter(|v| v.is_finite() && v.abs() < 1e20) else {
        return "暂无数据".into();
    };
    // Match the depth readout so shallow water does not appear level with the bed.
    let shallow = depth.is_some_and(|d| d > 0.0 && d < 0.001);
    let digits = if shallow { 6 } else { 3 };
    let threshold = if shallow { 0.0000005 } else { 0.0005 };
    let value = if value.abs() < threshold { 0.0 } else { value };
    format!("{value:.digits$} {unit}")
}

#[test]
fn rounded_levels_preserve_real_negative_elevations() {
    assert_eq!(level_text(Some(-0.00049), "m"), "0.000 m");
    assert_eq!(level_text(Some(-0.0), "ft"), "0.000 ft");
    assert_eq!(level_text(Some(-0.00051), "m"), "-0.001 m");
    assert_eq!(level_text(Some(f32::NAN), "m"), "暂无数据");
}

pub fn time_axis(times: &[f64], has_time_axis: bool) -> (f64, &'static str) {
    if !has_time_axis || times.is_empty() { return (1.0, "时段序号"); }
    let duration = (times[times.len()-1] - times[0]) * 86400.0;
    if duration < 120.0 {
        (86400.0, "模拟时间 (秒)")
    } else if duration < 7200.0 {
        (1440.0, "模拟时间 (分钟)")
    } else if duration < 172800.0 {
        (24.0, "模拟时间 (小时)")
    } else {
        (1.0, "模拟时间 (天)")
    }
}

fn frame_labels(times: &[f64], stamps: &[String], start: usize) -> Vec<String> {
    // HEC time stamps have whole-second resolution. Use the precise numeric
    // axis when consecutive frames would otherwise share the same label.
    let subsecond = times[start..].iter().any(|day| {
        let seconds = day * 86400.0;
        (seconds - seconds.round()).abs() >= 0.0005
    });
    (start..times.len()).map(|index| {
        if subsecond {
            let seconds = (times[index] * 86_400_000.0).round() / 1000.0;
            format!("模拟时间 {seconds} 秒")
        } else if stamps.len() == times.len() && !stamps[index].trim().is_empty() {
            super::display_date(&stamps[index])
        } else {
            format!("第 {} 时段", index - start + 1)
        }
    }).collect()
}

#[derive(Debug, Clone)]
pub struct GateSeries {
    pub name: String,
    pub frames: Vec<[f32; 4]>,
}

#[derive(Debug, Clone)]
pub struct Mesh2DData {
    pub file_path: String,
    pub units: Units,
    pub area_name: String,
    pub all_areas: Vec<String>,
    /// FacePoint coordinates [x, y] in world units.
    pub face_points: Vec<[f64; 2]>,
    /// Per-cell polygon vertex indices into `face_points` (real non-virtual cells).
    pub cell_polys: Vec<Vec<usize>>,
    /// Only concave cells need a precomputed triangulation.
    pub cell_triangles: Vec<Vec<u32>>,
    pub visible_cells: usize,
    /// Per-cell minimum bed elevation (NaN for virtual cells).
    pub cell_min_elev: Vec<f32>,
    /// True when any usable cell elevation is available.
    pub has_bed_elev: bool,
    /// Per-cell polygon area (for mesh-refinement visualization on raw `.gNN.hdf`).
    pub cell_area: Vec<f32>,
    pub min_area: f32,
    pub max_area: f32,
    /// World bounding box [min_x, min_y, max_x, max_y].
    pub bbox: [f64; 4],
    pub has_time_axis: bool,
    /// Simulation days or one-based output numbers when time is absent.
    pub times: Vec<f64>,
    /// Optional human-readable timestamps per frame.
    pub time_stamps: Vec<String>,
    /// Water surface [frame * n_cells + cell]. Empty if geometry-only `.gNN.hdf`.
    pub wse_frames: Vec<f32>,
    pub stage_swing: Option<StageSwing>,
    pub sediment_warning: Option<String>,
    pub gates: Vec<GateSeries>,
    bed_change: Option<TimedField>,
    minimum_change: Option<TimedField>,
    max_stage: Vec<[f32; 2]>,
    pub n_frames: usize,
    pub n_cells: usize,
    pub min_elev: f32,
    pub max_elev: f32,
    pub max_depth: f32,
    pub min_wse: f32,
    pub max_wse: f32,
    pub load_ms: f64,
}

#[derive(Debug, Clone, Copy)]
pub struct StageSwing {
    pub cell: usize,
    pub frame: usize,
    pub change: f32,
}

fn sediment_warning(diffusion_wave: bool, unconverged: usize) -> Option<String> {
    let mut message = String::new();
    if diffusion_wave {
        message.push_str("扩散波不适用于二维泥沙计算。请改用浅水方程（SWE-ELM）重算。");
    }
    if unconverged > 0 {
        message.push_str(&format!("有 {unconverged} 个泥沙计算步未收敛，请复核冲淤量。"));
    }
    (!message.is_empty()).then_some(message)
}

// Flag sustained alternation in recorded levels, without inferring a cause.
// Ignore isolated jumps, drying fronts, missing samples and small ripples.
fn stage_swing(
    levels: &[f32], cells: usize, polygons: &[Vec<usize>], bed: &[f32],
    shifts: Option<&TimedField>, units: Units,
) -> Option<StageSwing> {
    let minimum = match units {
        Units::Metric => 0.3,
        Units::Us => 0.3 / 0.3048,
        Units::Unknown => return None,
    };
    if cells == 0 || levels.len() / cells < 7 { return None; }
    let mut streaks = vec![0_u8; cells];
    let mut peak: Option<StageSwing> = None;
    for (frame, row) in levels.chunks_exact(cells).enumerate().skip(1) {
        for (cell, &current) in row.iter().enumerate() {
            let index = (frame - 1) * cells + cell;
            let previous = levels[index];
            let delta = current - previous;
            let streak = &mut streaks[cell];
            if delta.abs() < minimum || !valid_level(current) || !valid_level(previous)
                || polygons.get(cell).is_none_or(|poly| poly.len() < 3)
            {
                *streak = 0;
                continue;
            }
            let depth = |index: usize, level: f32| {
                let base = bed.get(cell).copied().filter(|&z| valid_level(z))?;
                let offset = shifts.map_or(Some(0.0), |field| field.at(index, cell))?;
                Some(level - base - offset)
            };
            let first = depth(frame - 1, previous).unwrap_or_default();
            let second = depth(frame, current).unwrap_or_default();
            if first.min(second) <= 0.0 || delta.abs() < 0.25 * first.max(second) {
                *streak = 0;
                continue;
            }
            if *streak > 0 && (previous - levels[index - cells]).signum() == delta.signum() {
                *streak = 0;
            }
            *streak = streak.saturating_add(1);
            if *streak < 6 { continue; }
            let start = if *streak == 6 { frame - 5 } else { frame };
            for end in start..=frame {
                let i = end * cells + cell;
                let change = (levels[i] - levels[i - cells]).abs();
                if peak.is_none_or(|p| change > p.change) {
                    peak = Some(StageSwing { cell, frame: end, change });
                }
            }
        }
    }
    peak
}

#[derive(Debug, Clone)]
struct TimedField {
    columns: usize,
    values: Vec<f32>,
    rows: Vec<Option<usize>>,
}

#[derive(Clone, Copy)]
pub struct DepthPeak {
    pub depth: f32,
    pub day: Option<f64>,
    pub from_summary: bool,
}

fn matching_frame(times: &[f64], day: f64) -> Option<usize> {
    let i = times.partition_point(|&time| time < day - 1e-9);
    (i < times.len() && (times[i] - day).abs() <= 1e-9).then_some(i)
}

impl TimedField {
    fn row(&self, frame: usize) -> Option<&[f32]> {
        let start = (*self.rows.get(frame)?)? * self.columns;
        self.values.get(start..start + self.columns)
    }

    fn at(&self, frame: usize, cell: usize) -> Option<f32> {
        self.row(frame)?.get(cell).copied().filter(|&v| valid_level(v))
    }
}

fn lowest_bed_changes(
    info: &[i32], columns: usize, changes: &[f32], rows: &[Option<usize>],
) -> Option<TimedField> {
    // One hydraulic column per elevation in the storage curve. Older results
    // stored a single cell average here, which cannot be indexed as a curve.
    if columns == 0 || info.len() % 2 != 0 || changes.len() % columns != 0 { return None; }
    let mut offsets = Vec::with_capacity(info.len() / 2);
    let mut end = 0;
    for cell in info.chunks_exact(2) {
        if cell[1] <= 0 {
            offsets.push(None);
            continue;
        }
        let first = usize::try_from(cell[0]).ok()?;
        end = first.checked_add(cell[1] as usize)?;
        if end > columns { return None; }
        offsets.push(Some(first));
    }
    if end != columns { return None; }
    let mut values = Vec::with_capacity(changes.len() / columns * offsets.len());
    for row in changes.chunks_exact(columns) {
        values.extend(offsets.iter().map(|offset| offset.map_or(f32::NAN, |i| row[i])));
    }
    Some(TimedField { columns: offsets.len(), values, rows: rows.to_vec() })
}

#[test]
fn depth_uses_the_lowest_wet_shelf_and_skips_virtual_cells() {
    let info = [0, 2, 2, 1, 0, 0];
    let changes = [-0.06, 0., 0.01, -0.08, 0., 0.02];
    let field = lowest_bed_changes(&info, 3, &changes, &[Some(0), None, Some(1)]).unwrap();
    assert_eq!(field.at(0, 0), Some(-0.06));
    assert_eq!(field.at(1, 1), None);
    assert_eq!(field.at(2, 1), Some(0.02));
    assert_eq!(field.at(2, 2), None);
    assert!(lowest_bed_changes(&info, 2, &changes, &[Some(0)]).is_none());
}

impl Mesh2DData {
    pub fn has_moving_bed(&self) -> bool {
        self.bed_change.is_some()
    }

    pub fn cell_bed_change(&self, frame: usize, cell: usize) -> Option<f32> {
        self.bed_change.as_ref()?.at(frame, cell)
    }

    pub fn cell_wse(&self, frame: usize, cell: usize) -> Option<f32> {
        if self.n_frames == 0 || frame >= self.n_frames || cell >= self.n_cells {
            return None;
        }
        let v = self.wse_frames[frame * self.n_cells + cell];
        if v.is_finite() && v.abs() < 1e20 {
            Some(v)
        } else {
            None
        }
    }

    fn bed_components(&self, frame: usize, cell: usize) -> Option<(f32, f32)> {
        let base = self.cell_min_elev.get(cell).copied().filter(|&v| valid_level(v))?;
        if !self.has_moving_bed() { return Some((base, 0.0)); }
        let change = self.minimum_change.as_ref().or(self.bed_change.as_ref())?;
        Some((base, change.at(frame, cell)?))
    }

    pub fn bed_elevation(&self, frame: usize, cell: usize) -> Option<f64> {
        let (base, change) = self.bed_components(frame, cell)?;
        // Small changes to a high datum can disappear in a single-precision sum.
        Some(f64::from(base) + f64::from(change))
    }

    pub fn bed(&self, frame: usize, cell: usize) -> Option<f32> {
        self.bed_elevation(frame, cell).map(|z| z as f32)
    }

    pub fn cell_depth(&self, frame: usize, cell: usize) -> Option<f32> {
        let (base, change) = self.bed_components(frame, cell)?;
        // Subtract the datum before applying small changes to a high bed.
        Some((self.cell_wse(frame, cell)? - base - change).max(0.0))
    }

    pub fn peak_depth(&self, cell: usize) -> Option<DepthPeak> {
        let mut sampled: Option<DepthPeak> = None;
        for (frame, &time) in self.times.iter().enumerate() {
            let Some(depth) = self.cell_depth(frame, cell) else { continue };
            if sampled.is_none_or(|previous| depth > previous.depth) {
                sampled = Some(DepthPeak { depth, day: self.has_time_axis.then_some(time), from_summary: false });
            }
        }
        // A water-level maximum determines peak depth only on a fixed bed.
        if self.bed_change.is_none() && self.has_time_axis {
            if let Some(&[stage, day]) = self.max_stage.get(cell) {
                let depth = (stage - self.bed(0, cell)?).max(0.0);
                let time = f64::from(day);
                let end = *self.times.last()?;
                let tolerance = 1e-7 * end.abs().max(1.0);
                if valid_level(stage) && valid_level(day) && time >= -tolerance && time <= end + tolerance
                    && sampled.is_none_or(|previous| depth >= previous.depth)
                {
                    // Older files can store zero in every timestamp column.
                    let known = time > 0.0 || self.cell_depth(0, cell) == Some(depth);
                    return Some(DepthPeak { depth, day: known.then_some(time), from_summary: true });
                }
            }
        }
        sampled
    }

    pub fn wet_counts(&self, frame: usize) -> (usize, usize) {
        let mut wet = 0;
        let mut valid = 0;
        for cell in 0..self.n_cells {
            if self.cell_polys[cell].len() < 3 { continue; }
            if let Some(depth) = self.cell_depth(frame, cell) {
                valid += 1;
                if depth > 0.0 { wet += 1; }
            }
        }
        (wet, valid)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct SectionLocation {
    pub river: String,
    pub reach: String,
    pub station: String,
}

// Geometry rows and result columns can follow different reach orders.
// Move the static terrain into result order, leaving time series untouched.
fn align_sections(
    geometry: Vec<SectionLocation>,
    results: Vec<SectionLocation>,
    bed: &mut [f32],
    profiles: &mut [Vec<[f64; 2]>],
) -> Vec<SectionLocation> {
    if results.is_empty() || geometry == results {
        return geometry;
    }
    let mut index = std::collections::HashMap::new();
    for (row, key) in geometry.iter().enumerate() {
        if !key.station.is_empty() {
            index.entry(key).and_modify(|x| *x = None).or_insert(Some(row));
        }
    }
    let mut seen = std::collections::HashSet::new();
    let duplicates: std::collections::HashSet<_> =
        results.iter().filter(|key| !seen.insert(*key)).collect();
    let old_bed = bed.to_vec();
    let mut old_profiles: Vec<_> = profiles.iter_mut().map(std::mem::take).collect();
    bed.fill(f32::NAN);
    for (col, key) in results.iter().enumerate() {
        if duplicates.contains(&key) { continue; }
        if let Some(&Some(row)) = index.get(key) {
            if let (Some(src), Some(dst)) = (old_bed.get(row), bed.get_mut(col)) { *dst = *src; }
            if let (Some(src), Some(dst)) = (old_profiles.get_mut(row), profiles.get_mut(col)) {
                *dst = std::mem::take(src);
            }
        }
    }
    results
}

#[derive(Debug, Clone, Copy)]
pub struct IterationPeak {
    pub error: f32,
    pub step: usize,
    pub elapsed_seconds: Option<f64>,
}

fn iteration_peak(values: &[f32], columns: usize, times: &[f64], steps: &[f32]) -> Option<IterationPeak> {
    if columns == 0 || values.len() % columns != 0 { return None; }
    let (index, error) = values.chunks_exact(columns).enumerate()
        .map(|(index, row)| (index, row[0].abs()))
        .filter(|&(_, error)| valid_level(error))
        .max_by(|a, b| a.1.total_cmp(&b.1))?;
    let step = index + 1;
    let count = values.len() / columns;
    // Iterations are recorded at computation steps, often much more
    // frequently than the saved profiles. Only label a verified time axis.
    let elapsed_seconds = steps.first().and_then(|&dt| {
        if !dt.is_finite() || dt <= 0.0 || times.first() != Some(&0.0)
            || steps.len() != times.len() || !steps.iter().all(|&v| v == dt) {
            return None;
        }
        let seconds = times.last()? * 86400.0;
        let duration = f64::from(dt) * count as f64;
        if (seconds - duration).abs() > (duration * 1e-7).min(f64::from(dt) * 0.01) {
            return None;
        }
        Some(f64::from(dt) * step as f64)
    });
    Some(IterationPeak { error, step, elapsed_seconds })
}

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub struct Profile1DData {
    pub file_path: String,
    pub units: Units,
    pub is_unsteady: bool,
    pub n_profiles_or_frames: usize,
    pub n_xs: usize,
    pub locations: Vec<SectionLocation>,
    pub profile_labels: Vec<String>,
    pub times: Vec<f64>,
    pub iteration_peak: Option<IterationPeak>,
    /// Row-major [row * n_xs + xs].
    pub wse: Vec<f32>,
    pub egl: Vec<f32>,
    pub flow: Vec<f32>,
    pub bed_min: Vec<f32>,
    invert: Option<TimedField>,
    snapshots: std::collections::HashMap<usize, Vec<Vec<[f64; 2]>>>,
    /// Per cross-section ground geometry: Vec of (station, elevation) points.
    pub xs_geom: Vec<Vec<[f64; 2]>>,
    pub load_ms: f64,
}

impl Profile1DData {
    pub fn has_moving_bed(&self) -> bool {
        self.invert.is_some()
    }

    pub fn bed_at(&self, row: usize) -> &[f32] {
        self.invert.as_ref().and_then(|field| field.row(row)).unwrap_or(&self.bed_min)
    }

    pub fn section_at(&self, row: usize, xs: usize) -> Option<&[[f64; 2]]> {
        let sections = match self.snapshots.get(&row) {
            Some(snapshot) => snapshot,
            None if self.invert.is_none() || self.times.get(row) == Some(&0.0) => &self.xs_geom,
            None => return None,
        };
        sections.get(xs).map(Vec::as_slice).filter(|points| points.len() >= 2)
    }
}

#[derive(Debug, Clone)]
pub struct Hdf5LoadBundle {
    pub mesh_2d: Option<Mesh2DData>,
    pub profile_1d: Option<Profile1DData>,
}

pub const INCOMPLETE_RESULT: &str = "计算已中止，结果不完整。请检查边界条件和计算步长。";
pub const UNFINISHED_RESULT: &str = "文件尚未记录计算完成。请确认计算和结果写入都已结束，再打开文件。";

pub struct Hdf5Library {
    lib: Library,
}

impl Hdf5Library {
    pub fn load(dll_path: &Path) -> Result<Self, String> {
        let lib = unsafe {
            #[cfg(windows)]
            {
                libloading::os::windows::Library::load_with_flags(dll_path, 0x0000_0008)
                    .map(Library::from)
            }
            #[cfg(not(windows))]
            {
                Library::new(dll_path)
            }
        }
        .map_err(|e| format!("Failed to load hdf5.dll ({}): {e}", dll_path.display()))?;

        // Silence HDF5 internal stderr noise
        unsafe {
            if let Ok(f) = lib.get::<unsafe extern "C" fn(HidT, *mut c_void, *mut c_void) -> HerrT>(
                b"H5Eset_auto2\0",
            ) {
                f(0, std::ptr::null_mut(), std::ptr::null_mut());
            }
        }
        Ok(Self { lib })
    }

    pub fn version(&self) -> String {
        unsafe {
            let f: libloading::Symbol<
                unsafe extern "C" fn(*mut c_uint, *mut c_uint, *mut c_uint) -> HerrT,
            > = match self.lib.get(b"H5get_libversion\0") {
                Ok(s) => s,
                Err(_) => return "unknown".into(),
            };
            let (mut maj, mut min, mut rel) = (0u32, 0u32, 0u32);
            if f(&mut maj, &mut min, &mut rel) >= 0 {
                format!("{maj}.{min}.{rel}")
            } else {
                "unknown".into()
            }
        }
    }

    pub fn load_ras_hdf(&self, path: &Path, preferred_area: Option<&str>) -> Result<Hdf5LoadBundle, String> {
        let t0 = Instant::now();
        let c_path = CString::new(path.to_string_lossy().as_bytes())
            .map_err(|_| "Invalid HDF5 path".to_string())?;

        unsafe {
            let h5f_open: libloading::Symbol<
                unsafe extern "C" fn(*const c_char, c_uint, HidT) -> HidT,
            > = self.lib.get(b"H5Fopen\0").map_err(|e| e.to_string())?;
            let h5f_close: libloading::Symbol<unsafe extern "C" fn(HidT) -> HerrT> =
                self.lib.get(b"H5Fclose\0").map_err(|e| e.to_string())?;

            let fid = h5f_open(c_path.as_ptr(), H5F_ACC_RDONLY, H5P_DEFAULT);
            if fid < 0 {
                return Err(format!("H5Fopen failed for {}", path.display()));
            }

            let status = self.text_attribute(fid, c"/Results/Unsteady/Summary", c"Solution")
                .unwrap_or_default().to_ascii_lowercase();
            if status.contains("running") {
                h5f_close(fid);
                return Err(UNFINISHED_RESULT.into());
            }
            if ["unstable", "abort", "terminat", "fail", "incomplete", "stopped", "cancel", "unsuccess",
                "error", "not complet", "not run", "not finish", "not successful", "crash"]
                .iter().any(|word| status.contains(word)) {
                h5f_close(fid);
                return Err(INCOMPLETE_RESULT.into());
            }
            let mesh_2d = self.try_load_2d(fid, path, preferred_area, t0);
            let profile_1d = self.try_load_1d(fid, path, t0);

            let _ = h5f_close(fid);

            if mesh_2d.is_none() && profile_1d.is_none() {
                return Err(format!(
                    "No 2D Flow Areas or 1D Cross Section results found in {}",
                    path.display()
                ));
            }
            Ok(Hdf5LoadBundle {
                mesh_2d,
                profile_1d,
            })
        }
    }

    unsafe fn text_attribute(&self, fid: HidT, group: &CStr, name: &CStr) -> Option<String> {
        let mut values = self.attribute_values(fid, group, name)?;
        if values.len() == 1 { values.pop() } else { None }
    }

    unsafe fn attribute_values(&self, fid: HidT, group: &CStr, name: &CStr) -> Option<Vec<String>> {
        let Ok(open) = self.lib.get::<unsafe extern "C" fn(HidT, *const c_char, *const c_char, HidT, HidT) -> HidT>(b"H5Aopen_by_name\0") else { return None };
        let Ok(get_type) = self.lib.get::<unsafe extern "C" fn(HidT) -> HidT>(b"H5Aget_type\0") else { return None };
        let Ok(get_space) = self.lib.get::<unsafe extern "C" fn(HidT) -> HidT>(b"H5Aget_space\0") else { return None };
        let Ok(count) = self.lib.get::<unsafe extern "C" fn(HidT) -> i64>(b"H5Sget_simple_extent_npoints\0") else { return None };
        let Ok(class) = self.lib.get::<unsafe extern "C" fn(HidT) -> c_int>(b"H5Tget_class\0") else { return None };
        let Ok(variable) = self.lib.get::<unsafe extern "C" fn(HidT) -> c_int>(b"H5Tis_variable_str\0") else { return None };
        let Ok(size) = self.lib.get::<unsafe extern "C" fn(HidT) -> usize>(b"H5Tget_size\0") else { return None };
        let Ok(read) = self.lib.get::<unsafe extern "C" fn(HidT, HidT, *mut c_void) -> HerrT>(b"H5Aread\0") else { return None };
        let Ok(close) = self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Aclose\0") else { return None };
        let Ok(close_t) = self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Tclose\0") else { return None };
        let Ok(close_s) = self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Sclose\0") else { return None };
        let attr = open(fid, group.as_ptr(), name.as_ptr(), H5P_DEFAULT, H5P_DEFAULT);
        if attr < 0 { return None; }
        let ty = get_type(attr);
        let space = get_space(attr);
        let value = (|| {
            if ty < 0 || space < 0 { return None; }
            let n = usize::try_from(count(space)).ok()?;
            let width = size(ty);
            let bytes = width.checked_mul(n)?;
            if n == 0 || n > 65536 || width == 0 || bytes > 4 * 1024 * 1024 { return None; }
            if class(ty) == H5T_STRING && variable(ty) == 0 {
                let mut buf = vec![0u8; bytes];
                if read(attr, ty, buf.as_mut_ptr().cast()) < 0 { return None; }
                return Some(buf.chunks_exact(width).map(|chunk| {
                    String::from_utf8_lossy(chunk).trim_matches(['\0', ' ', '\t']).to_owned()
                }).collect());
            }
            // Use HDF5's native conversion for scalar counters from older
            // floating-point results as well as integer-valued summaries.
            if n == 1 && matches!(class(ty), H5T_INTEGER | H5T_FLOAT) {
                let double = self.lib.get::<*const HidT>(b"H5T_NATIVE_DOUBLE_g\0").ok()?;
                let mut value = 0.0f64;
                if read(attr, **double, std::ptr::addr_of_mut!(value).cast()) >= 0 && value.is_finite() {
                    return Some(vec![value.to_string()]);
                }
            }
            None
        })();
        if space >= 0 { close_s(space); }
        if ty >= 0 { close_t(ty); }
        close(attr);
        value
    }

    unsafe fn sediment_notice(&self, fid: HidT, area: &str, single_area: bool) -> Option<String> {
        let plan = c"/Plan Data/Plan Parameters";
        let equations = self.attribute_values(fid, plan, c"2D Equation Set").unwrap_or_default();
        let index = self.attribute_values(fid, plan, c"2D Names")
            .and_then(|areas| areas.iter().position(|name| name == area))
            .or_else(|| (single_area && equations.len() == 1).then_some(0));
        let diffusion_wave = index.and_then(|i| equations.get(i)).is_some_and(|eq| {
            eq.eq_ignore_ascii_case("Diffusion Wave") || eq.eq_ignore_ascii_case("DWE")
        });
        let summary = format!("/Results/Unsteady/Output/Output Blocks/Sediment Bed/Summary Output/2D Flow Areas/{area}");
        let steps = CString::new(summary).ok()
            .and_then(|group| self.text_attribute(fid, &group, c"Unconverged Sediment Steps"))
            .and_then(|v| v.parse::<usize>().ok()).unwrap_or_default();
        sediment_warning(diffusion_wave, steps)
    }

    unsafe fn units(&self, fid: HidT) -> Units {
        self.text_attribute(fid, c"/", c"Units System")
            .map_or(Units::Unknown, |name| Units::from_name(&name))
    }

    unsafe fn link_exists(&self, fid: HidT, path: &str) -> bool {
        let Ok(c) = CString::new(path) else {
            return false;
        };
        let Ok(f) = self
            .lib
            .get::<unsafe extern "C" fn(HidT, *const c_char, HidT) -> c_int>(b"H5Lexists\0")
        else {
            return false;
        };
        // Check intermediate path segments safely
        let mut cur = String::new();
        for seg in path.trim_start_matches('/').split('/') {
            if seg.is_empty() {
                continue;
            }
            cur.push('/');
            cur.push_str(seg);
            let Ok(cs) = CString::new(cur.as_str()) else {
                return false;
            };
            if f(fid, cs.as_ptr(), H5P_DEFAULT) <= 0 {
                return false;
            }
        }
        let _ = c;
        true
    }

    unsafe fn list_children(&self, fid: HidT, group_path: &str, object_type: c_int) -> Vec<String> {
        if !self.link_exists(fid, group_path) {
            return Vec::new();
        }
        let Ok(cg) = CString::new(group_path) else {
            return Vec::new();
        };
        let Ok(g_open) = self
            .lib
            .get::<unsafe extern "C" fn(HidT, *const c_char, HidT) -> HidT>(b"H5Gopen2\0")
        else {
            return Vec::new();
        };
        let Ok(g_close) = self
            .lib
            .get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Gclose\0")
        else {
            return Vec::new();
        };
        let Ok(g_num) = self
            .lib
            .get::<unsafe extern "C" fn(HidT, *mut HsizeT) -> HerrT>(b"H5Gget_num_objs\0")
        else {
            return Vec::new();
        };
        let Ok(g_name) = self
            .lib
            .get::<unsafe extern "C" fn(HidT, HsizeT, *mut c_char, usize) -> SsizeT>(
                b"H5Gget_objname_by_idx\0",
            )
        else {
            return Vec::new();
        };
        let Ok(g_type) = self
            .lib
            .get::<unsafe extern "C" fn(HidT, HsizeT) -> c_int>(b"H5Gget_objtype_by_idx\0")
        else {
            return Vec::new();
        };

        let gid = g_open(fid, cg.as_ptr(), H5P_DEFAULT);
        if gid < 0 {
            return Vec::new();
        }
        let mut count: HsizeT = 0;
        let mut out = Vec::new();
        if g_num(gid, &mut count) >= 0 {
            let mut buf = [0u8; 256];
            for i in 0..count {
                // H5G_GROUP == 0 in HDF5 H5G_obj_t (H5G_DATASET == 1)
                if g_type(gid, i) == object_type {
                    let n = g_name(gid, i, buf.as_mut_ptr() as *mut c_char, buf.len());
                    if n > 0 {
                        let s = CStr::from_ptr(buf.as_ptr() as *const c_char)
                            .to_string_lossy()
                            .into_owned();
                        out.push(s);
                    }
                }
            }
        }
        let _ = g_close(gid);
        out
    }

    unsafe fn read_dataset_f64(&self, fid: HidT, path: &str) -> Option<(Vec<usize>, Vec<f64>)> {
        let (dims, raw) = self.read_dataset_numeric(fid, path)?;
        Some((dims, raw))
    }

    unsafe fn read_dataset_f32(&self, fid: HidT, path: &str) -> Option<(Vec<usize>, Vec<f32>)> {
        let (dims, raw) = self.read_dataset_numeric(fid, path)?;
        Some((dims, raw.into_iter().map(|v| v as f32).collect()))
    }

    unsafe fn read_dataset_i32(&self, fid: HidT, path: &str) -> Option<(Vec<usize>, Vec<i32>)> {
        let (dims, raw) = self.read_dataset_numeric(fid, path)?;
        Some((dims, raw.into_iter().map(|v| v.round() as i32).collect()))
    }

    unsafe fn read_dataset_numeric(&self, fid: HidT, path: &str) -> Option<(Vec<usize>, Vec<f64>)> {
        if !self.link_exists(fid, path) {
            return None;
        }
        let c_path = CString::new(path).ok()?;
        let d_open: libloading::Symbol<unsafe extern "C" fn(HidT, *const c_char, HidT) -> HidT> =
            self.lib.get(b"H5Dopen2\0").ok()?;
        let d_close: libloading::Symbol<unsafe extern "C" fn(HidT) -> HerrT> =
            self.lib.get(b"H5Dclose\0").ok()?;
        let d_space: libloading::Symbol<unsafe extern "C" fn(HidT) -> HidT> =
            self.lib.get(b"H5Dget_space\0").ok()?;
        let d_type: libloading::Symbol<unsafe extern "C" fn(HidT) -> HidT> =
            self.lib.get(b"H5Dget_type\0").ok()?;
        let d_read: libloading::Symbol<
            unsafe extern "C" fn(HidT, HidT, HidT, HidT, HidT, *mut c_void) -> HerrT,
        > = self.lib.get(b"H5Dread\0").ok()?;
        let s_ndims: libloading::Symbol<unsafe extern "C" fn(HidT) -> c_int> =
            self.lib.get(b"H5Sget_simple_extent_ndims\0").ok()?;
        let s_dims: libloading::Symbol<
            unsafe extern "C" fn(HidT, *mut HsizeT, *mut HsizeT) -> c_int,
        > = self.lib.get(b"H5Sget_simple_extent_dims\0").ok()?;
        let s_close: libloading::Symbol<unsafe extern "C" fn(HidT) -> HerrT> =
            self.lib.get(b"H5Sclose\0").ok()?;
        let t_native: libloading::Symbol<unsafe extern "C" fn(HidT, c_int) -> HidT> =
            self.lib.get(b"H5Tget_native_type\0").ok()?;
        let t_class: libloading::Symbol<unsafe extern "C" fn(HidT) -> c_int> =
            self.lib.get(b"H5Tget_class\0").ok()?;
        let t_size: libloading::Symbol<unsafe extern "C" fn(HidT) -> usize> =
            self.lib.get(b"H5Tget_size\0").ok()?;
        let t_sign: libloading::Symbol<unsafe extern "C" fn(HidT) -> c_int> =
            self.lib.get(b"H5Tget_sign\0").ok()?;
        let t_close: libloading::Symbol<unsafe extern "C" fn(HidT) -> HerrT> =
            self.lib.get(b"H5Tclose\0").ok()?;

        let did = d_open(fid, c_path.as_ptr(), H5P_DEFAULT);
        if did < 0 {
            return None;
        }
        let sid = d_space(did);
        let tid = d_type(did);
        let ntid = t_native(tid, H5T_DIR_ASCEND);

        let ndims = s_ndims(sid);
        let mut hdims = vec![0u64; ndims.max(0) as usize];
        if ndims > 0 {
            s_dims(sid, hdims.as_mut_ptr(), std::ptr::null_mut());
        }
        let dims: Vec<usize> = hdims.iter().map(|&d| d as usize).collect();
        let total: usize = if dims.is_empty() {
            1
        } else {
            dims.iter().product()
        };

        let cls = t_class(ntid);
        let sz = t_size(ntid);
        let signed = cls == H5T_INTEGER && t_sign(ntid) != H5T_SGN_NONE;

        let result = if total == 0 {
            Some((dims, Vec::new()))
        } else if cls == H5T_FLOAT && sz == 4 {
            let mut buf = vec![0.0f32; total];
            if d_read(did, ntid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf.as_mut_ptr() as *mut c_void) >= 0 {
                Some((dims, buf.into_iter().map(|x| x as f64).collect()))
            } else {
                None
            }
        } else if cls == H5T_FLOAT && sz == 8 {
            let mut buf = vec![0.0f64; total];
            if d_read(did, ntid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf.as_mut_ptr() as *mut c_void) >= 0 {
                Some((dims, buf))
            } else {
                None
            }
        } else if cls == H5T_INTEGER && sz == 4 && signed {
            let mut buf = vec![0i32; total];
            if d_read(did, ntid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf.as_mut_ptr() as *mut c_void) >= 0 {
                Some((dims, buf.into_iter().map(|x| x as f64).collect()))
            } else {
                None
            }
        } else if cls == H5T_INTEGER && sz == 4 && !signed {
            let mut buf = vec![0u32; total];
            if d_read(did, ntid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf.as_mut_ptr() as *mut c_void) >= 0 {
                Some((dims, buf.into_iter().map(|x| x as f64).collect()))
            } else {
                None
            }
        } else if cls == H5T_INTEGER && sz == 8 && signed {
            let mut buf = vec![0i64; total];
            if d_read(did, ntid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf.as_mut_ptr() as *mut c_void) >= 0 {
                Some((dims, buf.into_iter().map(|x| x as f64).collect()))
            } else {
                None
            }
        } else if cls == H5T_INTEGER && sz == 2 && signed {
            let mut buf = vec![0i16; total];
            if d_read(did, ntid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf.as_mut_ptr() as *mut c_void) >= 0 {
                Some((dims, buf.into_iter().map(|x| x as f64).collect()))
            } else {
                None
            }
        } else {
            None
        };

        let _ = t_close(ntid);
        let _ = t_close(tid);
        let _ = s_close(sid);
        let _ = d_close(did);
        result
    }

    unsafe fn read_dataset_fixed_strings(&self, fid: HidT, path: &str) -> Vec<String> {
        if !self.link_exists(fid, path) {
            return Vec::new();
        }
        let Ok(c_path) = CString::new(path) else {
            return Vec::new();
        };
        let (Ok(d_open), Ok(d_close), Ok(d_space), Ok(d_type), Ok(d_read), Ok(s_ndims), Ok(s_dims), Ok(s_close), Ok(t_class), Ok(t_size), Ok(t_vlen), Ok(t_close)) = (
            self.lib.get::<unsafe extern "C" fn(HidT, *const c_char, HidT) -> HidT>(b"H5Dopen2\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Dclose\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HidT>(b"H5Dget_space\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HidT>(b"H5Dget_type\0"),
            self.lib.get::<unsafe extern "C" fn(HidT, HidT, HidT, HidT, HidT, *mut c_void) -> HerrT>(b"H5Dread\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> c_int>(b"H5Sget_simple_extent_ndims\0"),
            self.lib.get::<unsafe extern "C" fn(HidT, *mut HsizeT, *mut HsizeT) -> c_int>(b"H5Sget_simple_extent_dims\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Sclose\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> c_int>(b"H5Tget_class\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> usize>(b"H5Tget_size\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> c_int>(b"H5Tis_variable_str\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Tclose\0"),
        ) else {
            return Vec::new();
        };

        let did = d_open(fid, c_path.as_ptr(), H5P_DEFAULT);
        if did < 0 {
            return Vec::new();
        }
        let sid = d_space(did);
        let tid = d_type(did);
        let mut out = Vec::new();
        if t_class(tid) == H5T_STRING && t_vlen(tid) <= 0 {
            let sz = t_size(tid);
            let ndims = s_ndims(sid);
            if ndims == 1 && sz > 0 && sz <= 512 {
                let mut d0: HsizeT = 0;
                s_dims(sid, &mut d0, std::ptr::null_mut());
                let n = d0 as usize;
                let mut raw = vec![0u8; n * sz];
                if d_read(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw.as_mut_ptr() as *mut c_void) >= 0 {
                    for chunk in raw.chunks_exact(sz) {
                        let end = chunk.iter().position(|&b| b == 0).unwrap_or(chunk.len());
                        out.push(String::from_utf8_lossy(&chunk[..end]).trim().to_string());
                    }
                }
            }
        }
        let _ = t_close(tid);
        let _ = s_close(sid);
        let _ = d_close(did);
        out
    }

    unsafe fn section_locations(&self, fid: HidT, count: usize) -> Vec<SectionLocation> {
        self.locations_at(fid, count, c"/Geometry/Cross Sections/Attributes")
    }

    unsafe fn routing_locations(&self, fid: HidT, count: usize) -> Vec<SectionLocation> {
        let base = c"/Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/Cross Section Attributes";
        let attributes = self.locations_at(fid, count, base);
        if !attributes.is_empty() { return attributes; }
        // Older outputs may carry geometry-order labels in Geometry Info.
        // Use the one-based computational node map when it is available.
        let mapping = "/Geometry/GeomPreprocess/NODE2ICS/ICS2NODE";
        if self.link_exists(fid, mapping) {
            if let Some((_, ids)) = self.read_dataset_i32(fid, mapping) {
                let nodes = self.locations_at(fid, ids.len(), c"/Geometry/GeomPreprocess/Node Info/Node Attributes");
                let ordered: Option<Vec<_>> = ids.iter().take(count).map(|&node| {
                    let i = usize::try_from(node).ok()?.checked_sub(1)?;
                    nodes.get(i).filter(|p| !p.station.is_empty()).cloned()
                }).collect();
                if let Some(rows) = ordered.filter(|v| v.len() == count) { return rows; }
            }
        }
        self.locations_at(fid, count, c"/Results/Unsteady/Geometry Info/Cross Section Attributes")
    }

    unsafe fn locations_at(&self, fid: HidT, count: usize, path: &CStr) -> Vec<SectionLocation> {
        if !self.link_exists(fid, path.to_str().unwrap_or_default()) { return Vec::new(); }
        // Project just the three fixed strings. The order and offsets of the
        // other compound fields vary between geometry versions.
        let (Ok(open), Ok(close), Ok(space), Ok(datatype), Ok(read), Ok(points), Ok(close_space),
             Ok(create), Ok(index), Ok(member), Ok(class), Ok(variable), Ok(size), Ok(insert), Ok(close_type)) = (
            self.lib.get::<unsafe extern "C" fn(HidT, *const c_char, HidT) -> HidT>(b"H5Dopen2\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Dclose\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HidT>(b"H5Dget_space\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HidT>(b"H5Dget_type\0"),
            self.lib.get::<unsafe extern "C" fn(HidT, HidT, HidT, HidT, HidT, *mut c_void) -> HerrT>(b"H5Dread\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> i64>(b"H5Sget_simple_extent_npoints\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Sclose\0"),
            self.lib.get::<unsafe extern "C" fn(c_int, usize) -> HidT>(b"H5Tcreate\0"),
            self.lib.get::<unsafe extern "C" fn(HidT, *const c_char) -> c_int>(b"H5Tget_member_index\0"),
            self.lib.get::<unsafe extern "C" fn(HidT, c_uint) -> HidT>(b"H5Tget_member_type\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> c_int>(b"H5Tget_class\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> c_int>(b"H5Tis_variable_str\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> usize>(b"H5Tget_size\0"),
            self.lib.get::<unsafe extern "C" fn(HidT, *const c_char, usize, HidT) -> HerrT>(b"H5Tinsert\0"),
            self.lib.get::<unsafe extern "C" fn(HidT) -> HerrT>(b"H5Tclose\0"),
        ) else { return Vec::new() };
        let dataset = open(fid, path.as_ptr(), H5P_DEFAULT);
        if dataset < 0 { return Vec::new(); }
        let source = datatype(dataset);
        let extent = space(dataset);
        const WIDTH: usize = 128;
        let layout = create(H5T_COMPOUND, 3 * WIDTH);
        let rows = (|| {
            if source < 0 || extent < 0 || layout < 0 || points(extent) != count as i64
                || class(source) != H5T_COMPOUND { return None; }
            let station = if index(source, c"RS".as_ptr()) >= 0 { c"RS" } else { c"Station" };
            if index(source, station.as_ptr()) < 0 { return None; }
            for (slot, name) in [c"River", c"Reach", station].into_iter().enumerate() {
                let field = index(source, name.as_ptr());
                if field < 0 { continue; }
                let ty = member(source, field as c_uint);
                if ty < 0 { return None; }
                let ok = class(ty) == H5T_STRING && variable(ty) == 0 && size(ty) <= WIDTH
                    && insert(layout, name.as_ptr(), slot * WIDTH, ty) >= 0;
                close_type(ty);
                if !ok { return None; }
            }
            let mut bytes = vec![[[0u8; WIDTH]; 3]; count];
            if read(dataset, layout, H5S_ALL, H5S_ALL, H5P_DEFAULT, bytes.as_mut_ptr().cast()) < 0 {
                return None;
            }
            let decode = |s: &[u8]| {
                let end = s.iter().position(|&v| v == 0).unwrap_or(s.len());
                std::str::from_utf8(&s[..end]).unwrap_or_default().trim().to_owned()
            };
            Some(bytes.iter().map(|[river, reach, station]| SectionLocation {
                river: decode(river), reach: decode(reach), station: decode(station),
            }).collect())
        })();
        if layout >= 0 { close_type(layout); }
        if source >= 0 { close_type(source); }
        if extent >= 0 { close_space(extent); }
        close(dataset);
        rows.unwrap_or_default()
    }

    unsafe fn try_load_2d(
        &self,
        fid: HidT,
        path: &Path,
        preferred_area: Option<&str>,
        t0: Instant,
    ) -> Option<Mesh2DData> {
        let areas: Vec<String> = self
            .list_children(fid, "/Geometry/2D Flow Areas", 0)
            .into_iter()
            .filter(|a| {
                self.link_exists(
                    fid,
                    &format!("/Geometry/2D Flow Areas/{a}/FacePoints Coordinate"),
                )
            })
            .collect();
        if areas.is_empty() {
            return None;
        }
        let area_name = preferred_area
            .and_then(|pref| areas.iter().find(|a| a.as_str() == pref).cloned())
            .unwrap_or_else(|| areas[0].clone());

        let base_g = format!("/Geometry/2D Flow Areas/{area_name}");
        let (fp_dims, fp_vals) = self.read_dataset_f64(fid, &format!("{base_g}/FacePoints Coordinate"))?;
        if fp_dims.len() != 2 || fp_dims[1] < 2 {
            return None;
        }
        let n_fp = fp_dims[0];
        if n_fp < 3 { return None; }
        let stride_fp = fp_dims[1];
        let mut face_points = Vec::with_capacity(n_fp);
        let mut bbox = [f64::INFINITY, f64::INFINITY, f64::NEG_INFINITY, f64::NEG_INFINITY];
        for i in 0..n_fp {
            let x = fp_vals[i * stride_fp];
            let y = fp_vals[i * stride_fp + 1];
            if x.is_finite() && y.is_finite() {
                bbox[0] = bbox[0].min(x);
                bbox[1] = bbox[1].min(y);
                bbox[2] = bbox[2].max(x);
                bbox[3] = bbox[3].max(y);
            }
            face_points.push([x, y]);
        }

        let (ci_dims, ci_vals) =
            self.read_dataset_i32(fid, &format!("{base_g}/Cells FacePoint Indexes"))?;
        if ci_dims.len() != 2 {
            return None;
        }
        let n_cells_geom = ci_dims[0];
        if n_cells_geom == 0 || !bbox.iter().all(|v| v.is_finite()) { return None; }
        let max_verts = ci_dims[1];

        let cell_min_elev_opt = self
            .read_dataset_f32(fid, &format!("{base_g}/Cells Minimum Elevation"))
            .map(|(_, v)| v);
        let has_bed_ds = cell_min_elev_opt.is_some();
        let cell_min_elev_raw = cell_min_elev_opt.unwrap_or_else(|| vec![f32::NAN; n_cells_geom]);


        let mut cell_polys = Vec::with_capacity(n_cells_geom);
        let mut cell_area = Vec::with_capacity(n_cells_geom);
        let mut cell_triangles = Vec::with_capacity(n_cells_geom);
        let mut visible_cells = 0;
        let mut min_elev = f32::INFINITY;
        let mut max_elev = f32::NEG_INFINITY;
        let mut min_area = f32::INFINITY;
        let mut max_area = f32::NEG_INFINITY;

        for c in 0..n_cells_geom {
            let mut poly = Vec::with_capacity(max_verts);
            for k in 0..max_verts {
                let idx = ci_vals[c * max_verts + k];
                if idx < 0 { continue; }
                let index = idx as usize;
                if index >= n_fp || !face_points[index].iter().all(|v| v.is_finite()) {
                    poly.clear();
                    break;
                }
                if poly.last() != Some(&index) { poly.push(index); }
            }
            if poly.len() > 1 && poly.first() == poly.last() { poly.pop(); }
            let signed_area = poly_area(&poly, &face_points);
            let area = signed_area.abs() as f32;
            let triangles = triangulate(&poly, &face_points, signed_area.signum());
            if area.is_finite() && area > 0.0 && triangles.is_some() {
                visible_cells += 1;
                min_area = min_area.min(area);
                max_area = max_area.max(area);
                if let Some(&z) = cell_min_elev_raw.get(c).filter(|&&v| valid_level(v)) {
                    min_elev = min_elev.min(z);
                    max_elev = max_elev.max(z);
                }
            } else {
                // Keep the slot so that HDF cell numbers and time-series offsets remain stable.
                poly.clear();
            }
            cell_area.push(area);
            cell_polys.push(poly);
            cell_triangles.push(triangles.unwrap_or_default());
        }
        if visible_cells == 0 { return None; }
        let has_bed_elev = has_bed_ds && min_elev.is_finite();
        if !min_elev.is_finite() {
            min_elev = 0.0;
            max_elev = 1.0;
        }

        // Optional unsteady 2D results
        let ts_base = "/Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series";
        let ws_path = format!("{ts_base}/2D Flow Areas/{area_name}/Water Surface");
        let has_time_axis = self.link_exists(fid, &format!("{ts_base}/Time"));
        let (n_frames, wse_frames, times, time_stamps, n_cells_res, total_frames) =
            if let Some((wdims, wvals)) = self.read_dataset_f32(fid, &ws_path) {
                if wdims.len() == 2 && wdims[0] > 0 && wdims[1] > 0 {
                    let nf = wdims[0];
                    let nc = wdims[1];
                    let t_vec = self
                        .read_dataset_f64(fid, &format!("{ts_base}/Time"))
                        .map(|(_, v)| v)
                        .unwrap_or_else(|| (1..=nf).map(|i| i as f64).collect());
                    let stamps = self.read_dataset_fixed_strings(fid, &format!("{ts_base}/Time Date Stamp"));
                    if !valid_time_axis(&t_vec, nf) { return None; }
                    let start = t_vec.partition_point(|&day| day < -1e-9);
                    if start == nf { return None; }
                    let stamps = frame_labels(&t_vec, &stamps, start);
                    (nf - start, wvals.into_iter().skip(start * nc).collect(), t_vec[start..].to_vec(), stamps, nc, nf)
                } else {
                    (0, Vec::new(), Vec::new(), Vec::new(), n_cells_geom, 0)
                }
            } else {
                (0, Vec::new(), Vec::new(), Vec::new(), n_cells_geom, 0)
            };

        let mut gates = Vec::new();
        if n_frames > 0 {
            let connections = format!("{ts_base}/2D Flow Areas/{area_name}/2D Hyd Conn");
            for connection in self.list_children(fid, &connections, 0) {
                let group = format!("{connections}/{connection}/Gate Groups");
                for gate in self.list_children(fid, &group, 1) {
                    let Some((dims, data)) = self.read_dataset_f32(fid, &format!("{group}/{gate}")) else {
                        continue;
                    };
                    // Opening, discharge and both stages must refer to the same
                    // timestamps as the map. Skip the negative warm-up times.
                    if dims != [total_frames, 6] || total_frames < n_frames { continue; }
                    let frames = data.chunks_exact(6).skip(total_frames - n_frames)
                        .map(|row| [row[0], row[1], row[2], row[3]]).collect();
                    let label = gate.strip_prefix("Gate #").and_then(|s| s.parse::<usize>().ok())
                        .map_or(gate, |index| format!("{index} 号闸门"));
                    gates.push(GateSeries { name: format!("{connection} · {label}"), frames });
                }
            }
        }
        let n_cells = n_cells_geom.min(n_cells_res);
        if cell_polys[n_cells..].iter().any(|poly| poly.len() >= 3) {
            return None;
        }
        // If result cell count differs slightly (virtual boundary cells), slice rows cleanly
        let wse_aligned = if n_frames > 0 && n_cells_res != n_cells {
            let mut v = Vec::with_capacity(n_frames * n_cells);
            for f in 0..n_frames {
                v.extend_from_slice(&wse_frames[f * n_cells_res..f * n_cells_res + n_cells]);
            }
            v
        } else {
            wse_frames
        };

        let output = "/Results/Unsteady/Output/Output Blocks";
        let sediment = format!("{output}/Sediment Bed/Unsteady Time Series");
        let bed_path = format!("{sediment}/2D Flow Areas/{area_name}/Cell Bed Change");
        let bed_change = if n_frames > 0 && self.link_exists(fid, &bed_path) {
            let (dims, values) = self.read_dataset_f32(fid, &bed_path)?;
            let (_, bed_times) = self.read_dataset_f64(fid, &format!("{sediment}/Time"))?;
            if !has_time_axis || dims.len() != 2 || !valid_time_axis(&bed_times, dims[0]) { return None; }
            let rows = times.iter().map(|&time| matching_frame(&bed_times, time)).collect();
            Some(TimedField { columns: dims[1], values, rows })
        } else {
            None
        };
        let hydraulic_path = format!("{sediment}/2D Flow Areas/{area_name}/Subcell Hydraulic Bed Change");
        let minimum_change = bed_change.as_ref().and_then(|bed| {
            if !self.link_exists(fid, &hydraulic_path) { return None; }
            let (shape, info) = self.read_dataset_i32(fid, &format!("{base_g}/Cells Volume Elevation Info"))?;
            if shape != [n_cells_geom, 2] { return None; }
            let (dims, changes) = self.read_dataset_f32(fid, &hydraulic_path)?;
            if dims.len() != 2 || dims[0] * bed.columns != bed.values.len() { return None; }
            lowest_bed_changes(&info, dims[1], &changes, &bed.rows)
        });
        let summary = format!("{output}/Base Output/Summary Output/2D Flow Areas/{area_name}/Maximum Water Surface");
        let max_stage = self.read_dataset_f32(fid, &summary)
            .filter(|(dims, _)| dims.len() == 2 && dims[0] == 2 && dims[1] >= visible_cells)
            .map(|(dims, data)| {
                let (levels, days) = data.split_at(dims[1]);
                levels.iter().zip(days).map(|(&z, &t)| [z, t]).collect()
            }).unwrap_or_default();

        let mut max_depth = 0.0f32;
        let mut min_wse = f32::INFINITY;
        let mut max_wse = f32::NEG_INFINITY;
        for f in 0..n_frames {
            for c in 0..n_cells {
                let ws = wse_aligned[f * n_cells + c];
                let z0 = cell_min_elev_raw.get(c).copied().unwrap_or(f32::NAN);
                if !valid_level(ws) || cell_polys[c].len() < 3 { continue; }
                let change = minimum_change.as_ref().or(bed_change.as_ref()).map_or(Some(0.0), |bed| bed.at(f, c));
                if let Some(dz) = change.filter(|_| valid_level(z0)) {
                    min_elev = min_elev.min(z0 + dz);
                    max_elev = max_elev.max(z0 + dz);
                    let depth = (ws - z0 - dz).max(0.0);
                    if depth <= 0.0 { continue; }
                    max_depth = max_depth.max(depth);
                }
                min_wse = min_wse.min(ws);
                max_wse = max_wse.max(ws);
            }
        }
        if !min_wse.is_finite() {
            min_wse = 0.0;
            max_wse = 0.0;
        }

        let units = self.units(fid).with_project_fallback(path);
        let sediment_warning = if bed_change.is_some() || self.link_exists(fid, &format!("{sediment}/2D Flow Areas/{area_name}"))
            || self.link_exists(fid, &format!("{output}/Sediment Transport/Unsteady Time Series/2D Flow Areas/{area_name}")) {
            self.sediment_notice(fid, &area_name, areas.len() == 1)
        } else {
            None
        };
        let stage_swing = stage_swing(&wse_aligned, n_cells, &cell_polys, &cell_min_elev_raw,
                                      minimum_change.as_ref().or(bed_change.as_ref()), units);
        Some(Mesh2DData {
            file_path: path.to_string_lossy().into_owned(),
            units,
            stage_swing,
            sediment_warning,
            area_name,
            all_areas: areas,
            face_points,
            cell_polys: cell_polys.into_iter().take(n_cells).collect(),
            cell_min_elev: cell_min_elev_raw.into_iter().take(n_cells).collect(),
            cell_triangles,
            visible_cells,
            has_bed_elev,
            cell_area: cell_area.into_iter().take(n_cells).collect(),
            min_area,
            max_area,
            bbox,
            has_time_axis,
            times,
            time_stamps,
            wse_frames: wse_aligned,
            gates,
            bed_change,
            minimum_change,
            max_stage,
            n_frames,
            n_cells,
            min_elev,
            max_elev,
            max_depth,
            min_wse,
            max_wse,
            load_ms: t0.elapsed().as_secs_f64() * 1000.0,
        })
    }

    unsafe fn try_load_1d(&self, fid: HidT, path: &Path, t0: Instant) -> Option<Profile1DData> {
        // 1. Try 1D Steady Profiles first
        let st_base = "/Results/Steady/Output/Output Blocks/Base Output/Steady Profiles/Cross Sections";
        if let Some((wdims, wse)) = self.read_dataset_f32(fid, &format!("{st_base}/Water Surface")) {
            if wdims.len() == 2 && wdims[0] > 0 && wdims[1] > 0 {
                let n_prof = wdims[0];
                let n_xs = wdims[1];
                let egl = self
                    .read_dataset_f32(fid, &format!("{st_base}/Energy Grade"))
                    .filter(|(dims, _)| dims == &wdims)
                    .map(|(_, v)| v)
                    .unwrap_or_default();
                let flow = self
                    .read_dataset_f32(fid, &format!("{st_base}/Flow"))
                    .filter(|(dims, _)| dims == &wdims)
                    .map(|(_, v)| v)
                    .unwrap_or_default();
                let mut labels = self.read_dataset_fixed_strings(
                    fid,
                    "/Results/Steady/Output/Output Blocks/Base Output/Steady Profiles/Profile Names",
                );
                if labels.len() != n_prof {
                    labels = (0..n_prof).map(|i| format!("方案 {}", i + 1)).collect();
                }
                let (bed_min, xs_geom) = self.extract_1d_bed_and_xs(fid, n_xs, None);
                return Some(Profile1DData {
                    file_path: path.to_string_lossy().into_owned(),
                    units: self.units(fid).with_project_fallback(path),
                    is_unsteady: false,
                    n_profiles_or_frames: n_prof,
                    n_xs,
                    locations: self.section_locations(fid, n_xs),
                    profile_labels: labels,
                    times: Vec::new(),
                    iteration_peak: None,
                    wse,
                    egl,
                    flow,
                    bed_min,
                    invert: None,
                    snapshots: Default::default(),
                    xs_geom,
                    load_ms: t0.elapsed().as_secs_f64() * 1000.0,
                });
            }
        }

        // 2. Try 1D Unsteady Cross Sections
        let un_base = "/Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series";
        if let Some((wdims, wse)) =
            self.read_dataset_f32(fid, &format!("{un_base}/Cross Sections/Water Surface"))
        {
            if wdims.len() == 2 && wdims[0] > 0 && wdims[1] > 0 {
                let nf = wdims[0];
                let n_xs = wdims[1];
                let flow = self
                    .read_dataset_f32(fid, &format!("{un_base}/Cross Sections/Flow"))
                    .filter(|(dims, _)| dims == &wdims)
                    .map(|(_, v)| v)
                    .unwrap_or_default();
                let times = self
                    .read_dataset_f64(fid, &format!("{un_base}/Time"))
                    .map(|(_, v)| v)
                    .unwrap_or_else(|| (1..=nf).map(|i| i as f64).collect());
                if !valid_time_axis(&times, nf) { return None; }
                let stamps = self.read_dataset_fixed_strings(fid, &format!("{un_base}/Time Date Stamp"));
                let start = times.partition_point(|&day| day < -1e-9);
                if start == nf { return None; }
                let labels = frame_labels(&times, &stamps, start);
                let (mut bed_min, mut xs_geom) = self.extract_1d_bed_and_xs(fid, n_xs, None);
                let locations = align_sections(
                    self.section_locations(fid, n_xs), self.routing_locations(fid, n_xs),
                    &mut bed_min, &mut xs_geom,
                );
                let blocks = "/Results/Unsteady/Output/Output Blocks";
                let errors = format!("{blocks}/Base Output/Summary Output/Computation Block/Global/1D Iteration Error");
                let iteration_peak = self.read_dataset_f32(fid, &errors)
                    .filter(|(dims, _)| dims.len() == 2 && dims[1] > 0)
                    .and_then(|(dims, values)| {
                        let dt = self.read_dataset_f32(fid, &format!("{un_base}/Time Step"))
                            .map(|(_, values)| values).unwrap_or_default();
                        iteration_peak(&values, dims[1], &times, &dt)
                    });
                let sediment = format!("{blocks}/Sediment/Sediment Time Series");
                let invert_path = format!("{sediment}/Cross Sections/Invert Elevation");
                let mut invert = None;
                let mut snapshots = std::collections::HashMap::new();
                if self.link_exists(fid, &invert_path) {
                    if !self.link_exists(fid, &format!("{un_base}/Time")) { return None; }
                    let (dims, values) = self.read_dataset_f32(fid, &invert_path)?;
                    let (_, bed_times) = self.read_dataset_f64(fid, &format!("{sediment}/Time"))?;
                    if dims.len() != 2 || dims[1] != n_xs || !valid_time_axis(&bed_times, dims[0]) { return None; }
                    let rows = times[start..].iter().map(|&time| matching_frame(&bed_times, time)).collect();
                    invert = Some(TimedField { columns: n_xs, values, rows });
                    // A missing moving-bed frame cannot use the initial bed for depth.
                    bed_min.fill(f32::NAN);
                    let se = format!("{blocks}/Sediment SE/Sediment Time Series");
                    let dates = self.read_dataset_fixed_strings(fid, &format!("{se}/Time Date Stamp"));
                    if let Some((_, days)) = self.read_dataset_f64(fid, &format!("{se}/Time")) {
                        if valid_time_axis(&days, dates.len()) {
                            for (stamp, day) in dates.iter().zip(days) {
                                let Some(row) = matching_frame(&times[start..], day) else { continue };
                                let (_, sections) = self.extract_1d_bed_and_xs(fid, n_xs, Some(stamp));
                                if sections.iter().any(|points| !points.is_empty()) {
                                    snapshots.insert(row, sections);
                                }
                            }
                        }
                    }
                }
                return Some(Profile1DData {
                    file_path: path.to_string_lossy().into_owned(),
                    units: self.units(fid).with_project_fallback(path),
                    is_unsteady: true,
                    n_profiles_or_frames: nf - start,
                    n_xs,
                    locations,
                    profile_labels: labels,
                    times: times.into_iter().skip(start).collect(),
                    iteration_peak,
                    wse: wse.into_iter().skip(start * n_xs).collect(),
                    egl: Vec::new(),
                    flow: flow.into_iter().skip(start * n_xs).collect(),
                    bed_min,
                    invert,
                    snapshots,
                    xs_geom,
                    load_ms: t0.elapsed().as_secs_f64() * 1000.0,
                });
            }
        }
        None
    }

    unsafe fn extract_1d_bed_and_xs(
        &self,
        fid: HidT,
        n_xs: usize,
        stamp: Option<&str>,
    ) -> (Vec<f32>, Vec<Vec<[f64; 2]>>) {
        let (info_path, value_path) = match stamp {
            Some(date) => {
                let base = format!("/Results/Unsteady/Output/Output Blocks/Sediment SE/Sediment Time Series/Cross Section SE/Station Elevation ({date})");
                (format!("{base} info"), format!("{base} values"))
            }
            None => ("/Geometry/Cross Sections/Station Elevation Info".into(),
                     "/Geometry/Cross Sections/Station Elevation Values".into()),
        };
        if let (Some((idims, info)), Some((vdims, vals))) = (
            self.read_dataset_i32(fid, &info_path),
            self.read_dataset_f32(fid, &value_path),
        ) {
            if idims.len() == 2 && idims[0] >= n_xs && idims[1] >= 2 && vdims.len() == 2 && vdims[1] >= 2 {
                let mut bed = Vec::with_capacity(n_xs);
                let mut geoms = Vec::with_capacity(n_xs);
                for xs in 0..n_xs {
                    let start = usize::try_from(info[xs * idims[1]]).unwrap_or(vdims[0]);
                    let cnt = info[xs * idims[1] + 1].max(0) as usize;
                    let mut zmin = f32::INFINITY;
                    if cnt < 2 || start + cnt > vdims[0] {
                        bed.push(f32::NAN);
                        geoms.push(Vec::new());
                        continue;
                    }
                    let mut pts = Vec::with_capacity(cnt);
                    for k in start..(start + cnt).min(vdims[0]) {
                        let st = vals[k * vdims[1]] as f64;
                        let z = vals[k * vdims[1] + 1];
                        if st.is_finite() && st.abs() < 1e20 && valid_level(z) {
                            zmin = zmin.min(z);
                            pts.push([st, z as f64]);
                        }
                    }
                    if pts.len() != cnt {
                        pts.clear();
                        zmin = f32::NAN;
                    }
                    bed.push(zmin);
                    geoms.push(pts);
                }
                return (bed, geoms);
            }
        }
        (vec![f32::NAN; n_xs], vec![Vec::new(); n_xs])
    }
}

fn valid_time_axis(times: &[f64], frames: usize) -> bool {
    times.len() == frames && times.iter().all(|v| v.is_finite()) && times.windows(2).all(|t| t[0] < t[1])
}

fn cross(a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> f64 {
    (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
}

fn poly_area(poly: &[usize], pts: &[[f64; 2]]) -> f64 {
    // Shift to a local origin before summing to preserve small areas at large map coordinates.
    let Some(&origin) = poly.first() else { return 0.0 };
    0.5 * poly.windows(2).map(|edge| cross(pts[origin], pts[edge[0]], pts[edge[1]])).sum::<f64>()
}

fn triangulate(poly: &[usize], pts: &[[f64; 2]], orientation: f64) -> Option<Vec<u32>> {
    let turn = |a: usize, b: usize, c: usize| orientation * cross(pts[poly[a]], pts[poly[b]], pts[poly[c]]);
    let n = poly.len();
    if n < 3 { return None; }
    if (0..n).all(|i| turn(i, (i+1)%n, (i+2)%n) >= 0.0) { return Some(Vec::new()); }

    // Clip ears in world coordinates once so rendering and hit testing agree at every zoom.
    let mut ring: Vec<usize> = (0..n).collect();
    let mut triangles = Vec::with_capacity(3 * (n-2));
    while ring.len() > 2 {
        let size = ring.len();
        let mut ear = None;
        for i in 0..size {
            let a = ring[(i+size-1)%size];
            let b = ring[i];
            let c = ring[(i+1)%size];
            if turn(a,b,c) <= 0.0 { continue; }
            if ring.iter().any(|&v| v != a && v != b && v != c
                && turn(a,b,v) >= 0.0 && turn(b,c,v) >= 0.0 && turn(c,a,v) >= 0.0) { continue; }
            triangles.extend([a as u32, b as u32, c as u32]);
            ear = Some(i);
            break;
        }
        ring.remove(ear?);
    }
    Some(triangles)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn result_columns_keep_their_own_terrain() {
        let key = |reach: &str| SectionLocation {
            river: "R".into(), reach: reach.into(), station: "1".into(),
        };
        let original = vec![key("A"), key("B"), key("C")];
        let columns = vec![key("B"), key("C"), key("A")];
        let mut bed = [5., 7., 11.];
        let mut profiles = [vec![[0., 5.]], vec![[0., 7.]], vec![[0., 11.]]];
        let labels = align_sections(original.clone(), columns.clone(), &mut bed, &mut profiles);
        assert_eq!(labels, columns);
        assert_eq!(bed, [7., 11., 5.]);
        assert_eq!(profiles[2], [[0., 5.]]);
        let missing = vec![key("X"), key("A"), key("A")];
        align_sections(columns, missing, &mut bed, &mut profiles);
        assert!(bed.iter().all(|v| v.is_nan()));
        assert!(profiles.iter().all(Vec::is_empty));
        let mut bed = [5., 7., 11.];
        align_sections(vec![key("A"),key("B"),key("B")], original, &mut bed, &mut profiles);
        assert_eq!(bed[0], 5.);
        assert!(bed[1].is_nan() && bed[2].is_nan());
    }

    #[test]
    fn sustained_alternation_ignores_dry_virtual_and_missing_cells() {
        let levels = [5., 1., 6., 1., 5., 1., 5.];
        let check = |values: &[f32], bottom, polygon| {
            stage_swing(values, 1, &[polygon], &[bottom], None, Units::Us)
        };
        let triangle = vec![0, 1, 2];
        let swing = check(&levels, 0., triangle.clone()).unwrap();
        assert_eq!((swing.frame, swing.cell, swing.change), (2, 0, 5.));
        let tailwater = [590.24, 588.80, 590.25, 588.80, 590.26, 588.78, 590.27];
        assert!(check(&tailwater, 585.19, triangle.clone()).is_some());
        assert!(check(&tailwater, 570., triangle.clone()).is_none());
        assert!(check(&levels, 1., triangle.clone()).is_none());
        assert!(check(&levels, 0., vec![]).is_none());
        assert!(check(&levels[..6], 0., triangle.clone()).is_none());
        assert!(check(&[1., 2., 4., 8., 16., 32., 64.], 0., triangle.clone()).is_none());
        assert!(check(&[5., 1., 5., f32::NAN, 5., 1., 5.], 0., triangle).is_none());
    }

    #[test]
    fn iteration_time_uses_computation_steps_and_checks_duration() {
        let errors = [0.01, 5., -0.04, 0., f32::NAN, 0., 0.02, 0.];
        let times = [0., 120. / 86400.];
        let peak = iteration_peak(&errors, 2, &times, &[30., 30.]).unwrap();
        assert_eq!((peak.error, peak.step, peak.elapsed_seconds), (0.04, 2, Some(60.)));
        for dt in [&[60., 60.][..], &[30., 10.], &[]] {
            assert_eq!(iteration_peak(&errors, 2, &times, dt).unwrap().elapsed_seconds, None);
        }
        assert!(iteration_peak(&[f32::NAN, 3.4e38], 1, &times, &[]).is_none());
    }

    #[test]
    fn subsecond_frames_keep_distinct_times_after_warmup() {
        let labels = frame_labels(&[-0.2 / 86400., 0., 0.2 / 86400.], &[], 1);
        assert_eq!(labels, ["模拟时间 0 秒", "模拟时间 0.2 秒"]);
        let labels = frame_labels(&[0., 1.5 / 86400.], &[], 0);
        assert_eq!(labels[1], "模拟时间 1.5 秒");
    }

    #[test]
    fn missing_bed_frames_are_not_interpolated() {
        let days = [0., 0.5, 1.];
        let rows = days.iter().map(|&t| matching_frame(&[0., 1.], t)).collect();
        let bed = TimedField { columns: 2, values: vec![-2., 3., -1., f32::NAN], rows };
        assert_eq!(bed.at(0, 0), Some(-2.));
        assert_eq!(bed.at(1, 0), None);
        assert_eq!(bed.at(2, 0), Some(-1.));
        assert_eq!(bed.at(2, 1), None);
        assert_eq!(bed.at(2, 2), None);
    }

    #[test]
    fn concave_cells_cover_only_their_interior_in_both_directions() {
        let pts = [[0.,0.],[3.,0.],[3.,3.],[2.,3.],[2.,1.],[0.,1.]]
            .map(|[x,y]| [x + 1e8, y + 1e8]);
        for poly in [[0,1,2,3,4,5], [5,4,3,2,1,0]] {
            let signed = poly_area(&poly, &pts);
            assert_eq!(signed.abs(), 5.0);
            let triangles = triangulate(&poly, &pts, signed.signum()).unwrap();
            let area: f64 = triangles.chunks_exact(3).map(|idx| {
                let triangle = [poly[idx[0] as usize],poly[idx[1] as usize],poly[idx[2] as usize]];
                poly_area(&triangle, &pts).abs()
            }).sum();
            assert_eq!(area, 5.0);
        }
    }
}
