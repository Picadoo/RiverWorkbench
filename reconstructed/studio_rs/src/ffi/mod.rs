pub mod dss;
pub mod hdf5;

pub fn elapsed_label(seconds: f64) -> String {
    let millis = (seconds * 1000.0).round() as u64;
    if millis == 0 { return "模拟开始时".into(); }
    let hours = millis / 3_600_000;
    let minutes = millis / 60_000 % 60;
    let seconds = millis % 60_000;
    let mut units = Vec::new();
    if hours > 0 { units.push(format!("{hours}小时")); }
    if minutes > 0 { units.push(format!("{minutes}分")); }
    if seconds > 0 { units.push(format!("{}秒", seconds as f64 / 1000.0)); }
    format!("模拟开始后 {}", units.join(""))
}

/// HEC dates can use either mixed-case or uppercase English month names.
pub fn display_date(raw: &str) -> String {
    let text = raw.trim();
    let Some(date) = text.get(..9).filter(|s| s.is_ascii()) else {
        return text.into();
    };
    let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"];
    let Some(month) = months.iter().position(|s| s.eq_ignore_ascii_case(&date[2..5])) else {
        return text.into();
    };
    let suffix = &text[9..];
    if !date[..2].bytes().chain(date[5..].bytes()).all(|b| b.is_ascii_digit())
        || (!suffix.is_empty() && !suffix.starts_with(' '))
    {
        return text.into();
    }
    format!("{}-{:02}-{}{suffix}", &date[5..], month + 1, &date[..2])
}

#[test]
fn dates_preserve_clock_time_and_unrecognized_input() {
    assert_eq!(display_date("08Apr1999 00:00:00"), "1999-04-08 00:00:00");
    assert_eq!(display_date("01FEB1999"), "1999-02-01");
    assert_eq!(display_date("入库流量"), "入库流量");
}
