//! Direct zero-overhead Rust FFI to our pure-C11 `hec_dss_core.dll` (DSS-6 & DSS-7).

use libloading::Library;
use std::ffi::{c_char, c_void, CStr, CString};
use std::path::Path;
use std::time::Instant;

#[repr(C)]
#[derive(Debug, Clone)]
pub struct RawTsInfo {
    pub record_type: i32,
    pub number_values: i32,
    pub start_julian: i32,
    pub start_time_sec: i32,
    pub interval_sec: i32,
    pub time_granularity_sec: i32,
    pub julian_base_date: i32,
    pub time_offset_sec: i32,
    pub is_irregular: i32,
    pub is_double: i32,
    pub compression_flag: i32,
    pub block_start_pos: i32,
    pub block_end_pos: i32,
    pub units: [c_char; 64],
    pub data_type: [c_char; 64],
    pub time_zone: [c_char; 64],
}

impl Default for RawTsInfo {
    fn default() -> Self {
        unsafe { std::mem::zeroed() }
    }
}

#[repr(C)]
#[derive(Debug, Clone)]
pub struct RawPdInfo {
    pub record_type: i32,
    pub number_ordinates: i32,
    pub number_curves: i32,
    pub independent_is_x: i32,
    pub is_double: i32,
    pub units_ind: [c_char; 64],
    pub type_ind: [c_char; 64],
    pub units_dep: [c_char; 64],
    pub type_dep: [c_char; 64],
}

impl Default for RawPdInfo {
    fn default() -> Self {
        unsafe { std::mem::zeroed() }
    }
}

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub struct DssCatalogEntry {
    pub pathname: String,
    pub record_type: i32,
    pub parts: [String; 6],
}

impl DssCatalogEntry {
    pub fn kind_badge(&self) -> &'static str {
        match self.record_type {
            100 | 102 | 105 | 107 => "RTS",
            110 | 115 => "ITS",
            200 | 205 => "PD",
            300 => "TXT",
            20 => "LOC",
            420 => "GRD",
            _ => "REC",
        }
    }

    pub fn is_time_series(&self) -> bool {
        matches!(self.record_type, 100 | 102 | 105 | 107 | 110 | 115)
    }

    pub fn is_paired_data(&self) -> bool {
        matches!(self.record_type, 200 | 205)
    }
}

#[allow(dead_code)]
#[derive(Debug, Clone)]
pub struct DssTimeSeries {
    pub pathname: String,
    pub times_hours: Vec<f64>,
    pub values: Vec<f64>,
    pub units: String,
    pub data_type: String,
    pub start_date: String,
    pub is_irregular: bool,
    pub min_val: f64,
    pub max_val: f64,
    pub mean_val: f64,
    pub valid_count: usize,
}

#[derive(Debug, Clone)]
pub struct DssPairedData {
    pub pathname: String,
    pub ordinates: Vec<f64>,
    pub curves: Vec<Vec<f64>>,
    pub units_ind: String,
    pub type_ind: String,
    pub units_dep: String,
    pub type_dep: String,
}

#[derive(Debug, Clone)]
pub enum DssRecordPayload {
    TimeSeries(DssTimeSeries),
    PairedData(DssPairedData),
    Unsupported(String),
}

#[derive(Debug, Clone)]
pub struct DssCatalogSummary {
    pub file_path: String,
    pub dss_version: i32,
    pub entries: Vec<DssCatalogEntry>,
    pub load_ms: f64,
}

pub struct DssLibrary {
    lib: Library,
}

impl DssLibrary {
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
        .map_err(|e| format!("Failed to load hec_dss_core.dll ({}): {e}", dll_path.display()))?;
        Ok(Self { lib })
    }

    pub fn version_string(&self) -> String {
        unsafe {
            let f: libloading::Symbol<unsafe extern "C" fn() -> *const c_char> =
                match self.lib.get(b"hec_dss_version_string\0") {
                    Ok(s) => s,
                    Err(_) => return "unknown".into(),
                };
            let ptr = f();
            if ptr.is_null() {
                "unknown".into()
            } else {
                CStr::from_ptr(ptr).to_string_lossy().into_owned()
            }
        }
    }

    pub fn load_catalog(&self, dss_path: &Path) -> Result<DssCatalogSummary, String> {
        let t0 = Instant::now();
        let c_path = CString::new(dss_path.to_string_lossy().as_bytes())
            .map_err(|_| "Invalid DSS path (interior NUL)".to_string())?;

        unsafe {
            let open_ro: libloading::Symbol<
                unsafe extern "C" fn(*const c_char, *mut *mut c_void) -> i32,
            > = self
                .lib
                .get(b"hec_dss_open_readonly\0")
                .map_err(|e| e.to_string())?;
            let close: libloading::Symbol<unsafe extern "C" fn(*mut c_void) -> i32> = self
                .lib
                .get(b"hec_dss_close\0")
                .map_err(|e| e.to_string())?;
            let get_ver: libloading::Symbol<unsafe extern "C" fn(*mut c_void) -> i32> = self
                .lib
                .get(b"hec_dss_get_version\0")
                .map_err(|e| e.to_string())?;
            let cat_count: libloading::Symbol<unsafe extern "C" fn(*mut c_void) -> i32> = self
                .lib
                .get(b"hec_dss_catalog_count\0")
                .map_err(|e| e.to_string())?;
            let cat_get: libloading::Symbol<
                unsafe extern "C" fn(*mut c_void, i32, *mut c_char, i32, *mut i32) -> i32,
            > = self
                .lib
                .get(b"hec_dss_catalog_get\0")
                .map_err(|e| e.to_string())?;

            let mut handle: *mut c_void = std::ptr::null_mut();
            let rc = open_ro(c_path.as_ptr(), &mut handle);
            if rc != 0 || handle.is_null() {
                return Err(format!("hec_dss_open_readonly failed (rc={rc})"));
            }

            let ver = get_ver(handle);
            let n = cat_count(handle).max(0) as usize;
            let mut entries = Vec::with_capacity(n);
            let mut buf = [0u8; 512];

            for i in 0..n {
                let mut rtype: i32 = 0;
                let rc_get = cat_get(
                    handle,
                    i as i32,
                    buf.as_mut_ptr() as *mut c_char,
                    buf.len() as i32,
                    &mut rtype,
                );
                if rc_get == 0 {
                    let s = CStr::from_ptr(buf.as_ptr() as *const c_char)
                        .to_string_lossy()
                        .into_owned();
                    let parts = split_dss_parts(&s);
                    entries.push(DssCatalogEntry {
                        pathname: s,
                        record_type: rtype,
                        parts,
                    });
                }
            }
            let _ = close(handle);

            Ok(DssCatalogSummary {
                file_path: dss_path.to_string_lossy().into_owned(),
                dss_version: ver,
                entries,
                load_ms: t0.elapsed().as_secs_f64() * 1000.0,
            })
        }
    }

    pub fn read_record(
        &self,
        dss_path: &Path,
        pathname: &str,
        record_type_hint: i32,
    ) -> Result<DssRecordPayload, String> {
        let c_path = CString::new(dss_path.to_string_lossy().as_bytes())
            .map_err(|_| "Invalid DSS path".to_string())?;
        let c_rec = CString::new(pathname.as_bytes())
            .map_err(|_| "Invalid DSS pathname".to_string())?;

        unsafe {
            let open_ro: libloading::Symbol<
                unsafe extern "C" fn(*const c_char, *mut *mut c_void) -> i32,
            > = self
                .lib
                .get(b"hec_dss_open_readonly\0")
                .map_err(|e| e.to_string())?;
            let close: libloading::Symbol<unsafe extern "C" fn(*mut c_void) -> i32> = self
                .lib
                .get(b"hec_dss_close\0")
                .map_err(|e| e.to_string())?;
            let rec_type_fn: libloading::Symbol<
                unsafe extern "C" fn(*mut c_void, *const c_char) -> i32,
            > = self
                .lib
                .get(b"hec_dss_record_type\0")
                .map_err(|e| e.to_string())?;

            let mut handle: *mut c_void = std::ptr::null_mut();
            let rc = open_ro(c_path.as_ptr(), &mut handle);
            if rc != 0 || handle.is_null() {
                return Err(format!("Failed to open DSS file (rc={rc})"));
            }

            let rtype = if record_type_hint > 0 {
                record_type_hint
            } else {
                rec_type_fn(handle, c_rec.as_ptr())
            };

            let res = if matches!(rtype, 100 | 102 | 105 | 107 | 110 | 115) {
                self.read_ts_inner(handle, &c_rec, pathname)
            } else if matches!(rtype, 200 | 205) {
                self.read_pd_inner(handle, &c_rec, pathname)
            } else {
                Ok(DssRecordPayload::Unsupported(format!(
                    "Record type {rtype} is metadata/non-numeric"
                )))
            };

            let _ = close(handle);
            res
        }
    }

    unsafe fn read_ts_inner(
        &self,
        handle: *mut c_void,
        c_rec: &CString,
        pathname: &str,
    ) -> Result<DssRecordPayload, String> {
        let read_info: libloading::Symbol<
            unsafe extern "C" fn(*mut c_void, *const c_char, *mut RawTsInfo) -> i32,
        > = self
            .lib
            .get(b"hec_dss_read_ts_info\0")
            .map_err(|e| e.to_string())?;
        let read_ts: libloading::Symbol<
            unsafe extern "C" fn(
                *mut c_void,
                *const c_char,
                *mut RawTsInfo,
                *mut i32,
                *mut f64,
                i32,
            ) -> i32,
        > = self
            .lib
            .get(b"hec_dss_read_ts\0")
            .map_err(|e| e.to_string())?;
        let jul_to_date: libloading::Symbol<
            unsafe extern "C" fn(i32, *mut c_char, i32) -> i32,
        > = self
            .lib
            .get(b"hec_dss_julian_to_date\0")
            .map_err(|e| e.to_string())?;

        let mut info = RawTsInfo::default();
        let rc = read_info(handle, c_rec.as_ptr(), &mut info);
        if rc != 0 {
            return Err(format!("hec_dss_read_ts_info failed (rc={rc})"));
        }
        let n = info.number_values.max(0) as usize;
        let mut times_raw = vec![0i32; n.max(1)];
        let mut values_raw = vec![0.0f64; n.max(1)];
        let rc2 = read_ts(
            handle,
            c_rec.as_ptr(),
            &mut info,
            times_raw.as_mut_ptr(),
            values_raw.as_mut_ptr(),
            n as i32,
        );
        if rc2 != 0 {
            return Err(format!("hec_dss_read_ts failed (rc={rc2})"));
        }

        let gran = if info.time_granularity_sec > 0 { info.time_granularity_sec as f64 } else { 60.0 };
        let first_valid_i = (0..n).find(|&i| valid_sample(values_raw[i]));
        let t_base = first_valid_i
            .map(|i| times_raw[i] as f64)
            .unwrap_or(if n > 0 { times_raw[0] as f64 } else { 0.0 });
        let mut times_hours = Vec::with_capacity(n);
        let mut values = Vec::with_capacity(n);
        let mut min_v = f64::INFINITY;
        let mut max_v = f64::NEG_INFINITY;
        let mut sum_v = 0.0f64;
        let mut valid_n = 0usize;

        for i in 0..n {
            let v = values_raw[i];
            let hr = if info.is_irregular != 0 || times_raw[i] != 0 || i == 0 {
                ((times_raw[i] as f64) - t_base) * gran / 3600.0
            } else {
                ((i as f64) - (first_valid_i.unwrap_or(0) as f64))
                    * (info.interval_sec.max(1) as f64)
                    / 3600.0
            };
            if valid_sample(v) {
                times_hours.push(hr);
                values.push(v);
                min_v = min_v.min(v);
                max_v = max_v.max(v);
                sum_v += v;
                valid_n += 1;
            } else if valid_n > 0 && values.last().is_some_and(|last| last.is_finite()) {
                // Break the line across a missing run without inventing samples.
                times_hours.push(hr);
                values.push(f64::NAN);
            }
        }

        let mut dbuf = [0u8; 64];
        let _ = jul_to_date(
            info.start_julian,
            dbuf.as_mut_ptr() as *mut c_char,
            dbuf.len() as i32,
        );
        let start_date = c_buf_to_string(&dbuf);

        Ok(DssRecordPayload::TimeSeries(DssTimeSeries {
            pathname: pathname.to_string(),
            times_hours,
            values,
            units: c_char_buf_to_string(&info.units),
            data_type: c_char_buf_to_string(&info.data_type),
            start_date,
            is_irregular: info.is_irregular != 0,
            min_val: if valid_n > 0 { min_v } else { 0.0 },
            max_val: if valid_n > 0 { max_v } else { 0.0 },
            mean_val: if valid_n > 0 {
                sum_v / (valid_n as f64)
            } else {
                0.0
            },
            valid_count: valid_n,
        }))
    }

    unsafe fn read_pd_inner(
        &self,
        handle: *mut c_void,
        c_rec: &CString,
        pathname: &str,
    ) -> Result<DssRecordPayload, String> {
        let read_info: libloading::Symbol<
            unsafe extern "C" fn(*mut c_void, *const c_char, *mut RawPdInfo) -> i32,
        > = self
            .lib
            .get(b"hec_dss_read_pd_info\0")
            .map_err(|e| e.to_string())?;
        let read_pd: libloading::Symbol<
            unsafe extern "C" fn(
                *mut c_void,
                *const c_char,
                *mut RawPdInfo,
                *mut f64,
                i32,
                *mut f64,
                i32,
            ) -> i32,
        > = self
            .lib
            .get(b"hec_dss_read_pd\0")
            .map_err(|e| e.to_string())?;

        let mut info = RawPdInfo::default();
        let rc = read_info(handle, c_rec.as_ptr(), &mut info);
        if rc != 0 {
            return Err(format!("hec_dss_read_pd_info failed (rc={rc})"));
        }
        let n_ord = info.number_ordinates.max(0) as usize;
        let n_crv = info.number_curves.max(0) as usize;
        let n_vals = n_ord.saturating_mul(n_crv);
        let mut ord = vec![0.0f64; n_ord.max(1)];
        let mut vals = vec![0.0f64; n_vals.max(1)];
        let rc2 = read_pd(
            handle,
            c_rec.as_ptr(),
            &mut info,
            ord.as_mut_ptr(),
            n_ord as i32,
            vals.as_mut_ptr(),
            n_vals as i32,
        );
        if rc2 != 0 {
            return Err(format!("hec_dss_read_pd failed (rc={rc2})"));
        }
        ord.truncate(n_ord);
        for value in ord.iter_mut().chain(vals.iter_mut()) {
            if !valid_sample(*value) { *value = f64::NAN; }
        }
        let mut curves = Vec::with_capacity(n_crv);
        for c in 0..n_crv {
            let start = c * n_ord;
            let end = (start + n_ord).min(vals.len());
            curves.push(vals[start..end].to_vec());
        }

        Ok(DssRecordPayload::PairedData(DssPairedData {
            pathname: pathname.to_string(),
            ordinates: ord,
            curves,
            units_ind: c_char_buf_to_string(&info.units_ind),
            type_ind: c_char_buf_to_string(&info.type_ind),
            units_dep: c_char_buf_to_string(&info.units_dep),
            type_dep: c_char_buf_to_string(&info.type_dep),
        }))
    }
}

fn valid_sample(value: f64) -> bool {
    value.is_finite() && value != -901.0 && value > -1e30
}

pub fn export_record_csv(payload: &DssRecordPayload, out_path: &Path) -> Result<(), String> {
    use std::fmt::Write;
    let mut s = String::new();
    match payload {
        DssRecordPayload::TimeSeries(ts) => {
            let _ = writeln!(s, "time_hours,value ({})", ts.units);
            for (&t, &v) in ts.times_hours.iter().zip(ts.values.iter()) {
                if v.is_finite() {
                    let _ = writeln!(s, "{t:.6},{v:.6}");
                }
            }
        }
        DssRecordPayload::PairedData(pd) => {
            let _ = write!(s, "ordinate ({})", pd.units_ind);
            for ci in 0..pd.curves.len() {
                let _ = write!(s, ",curve_{} ({})", ci + 1, pd.units_dep);
            }
            let _ = writeln!(s);
            for (i, &x) in pd.ordinates.iter().enumerate() {
                if x.is_finite() { let _ = write!(s, "{x:.6}"); }
                for crv in &pd.curves {
                    s.push(',');
                    if let Some(y) = crv.get(i).filter(|v| v.is_finite()) {
                        let _ = write!(s, "{y:.6}");
                    }
                }
                let _ = writeln!(s);
            }
        }
        DssRecordPayload::Unsupported(msg) => {
            return Err(msg.clone());
        }
    }
    std::fs::write(out_path, s).map_err(|e| format!("Failed writing CSV: {e}"))
}

pub fn split_dss_parts(pathname: &str) -> [String; 6] {
    let trimmed = pathname.strip_prefix('/').unwrap_or(pathname);
    let mut parts: [String; 6] = Default::default();
    for (i, seg) in trimmed.split('/').take(6).enumerate() {
        parts[i] = seg.to_string();
    }
    parts
}

fn c_char_buf_to_string(buf: &[c_char]) -> String {
    let bytes: Vec<u8> = buf
        .iter()
        .take_while(|&&c| c != 0)
        .map(|&c| c as u8)
        .collect();
    String::from_utf8_lossy(&bytes).trim().to_string()
}

fn c_buf_to_string(buf: &[u8]) -> String {
    let len = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    String::from_utf8_lossy(&buf[..len]).trim().to_string()
}

#[test]
fn preserves_blank_basin_in_dss_path() {
    let parts = split_dss_parts("//Station/Flow/01JAN2000/1HOUR/Test/");
    assert_eq!(parts, ["", "Station", "Flow", "01JAN2000", "1HOUR", "Test"]);
}
