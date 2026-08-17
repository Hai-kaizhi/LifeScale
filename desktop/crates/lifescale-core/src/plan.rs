//! v0.5 period-plan contract.
//!
//! Plan files deliberately have only one hard contract: their vault-relative
//! path. The Markdown body is preserved verbatim; headings, task-list items and
//! links are disposable projections rebuilt on every load.

use chrono::{Datelike, Duration, NaiveDate, Weekday};
use serde::{Deserialize, Serialize};

pub const PLAN_ROOT: &str = "计划";
pub const WEEK_PLAN_DIR: &str = "计划/周";
pub const MONTH_PLAN_DIR: &str = "计划/月";
pub const YEAR_PLAN_DIR: &str = "计划/年";

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PlanKind {
    Week,
    Month,
    Year,
}

#[derive(Clone, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanPeriod {
    pub kind: PlanKind,
    pub key: String,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanHeading {
    pub level: u8,
    pub text: String,
    pub line_number: usize,
    pub anchor: String,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanCheckbox {
    pub checked: bool,
    pub text: String,
    pub line_number: usize,
    pub heading: Option<String>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanLink {
    pub text: String,
    pub target: String,
    pub line_number: usize,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanDocument {
    pub period: PlanPeriod,
    pub path: String,
    pub source: String,
    pub headings: Vec<PlanHeading>,
    pub checkboxes: Vec<PlanCheckbox>,
    pub links: Vec<PlanLink>,
}

pub fn plan_path(period: &PlanPeriod) -> Option<String> {
    if !valid_period(period) {
        return None;
    }
    let dir = match period.kind {
        PlanKind::Week => WEEK_PLAN_DIR,
        PlanKind::Month => MONTH_PLAN_DIR,
        PlanKind::Year => YEAR_PLAN_DIR,
    };
    Some(format!("{dir}/{}.md", period.key))
}

pub fn period_from_plan_path(path: &str) -> Option<PlanPeriod> {
    let normalized = path.replace('\\', "/");
    let (kind, prefix) = if normalized.starts_with(&format!("{WEEK_PLAN_DIR}/")) {
        (PlanKind::Week, WEEK_PLAN_DIR)
    } else if normalized.starts_with(&format!("{MONTH_PLAN_DIR}/")) {
        (PlanKind::Month, MONTH_PLAN_DIR)
    } else if normalized.starts_with(&format!("{YEAR_PLAN_DIR}/")) {
        (PlanKind::Year, YEAR_PLAN_DIR)
    } else {
        return None;
    };
    let file = normalized.strip_prefix(prefix)?.strip_prefix('/')?;
    if file.contains('/') || !file.ends_with(".md") {
        return None;
    }
    let period = PlanPeriod {
        kind,
        key: file[..file.len() - 3].to_owned(),
    };
    valid_period(&period).then_some(period)
}

pub fn shift_period(period: &PlanPeriod, amount: i32) -> Option<PlanPeriod> {
    match period.kind {
        PlanKind::Week => {
            let (year, week) = parse_week_key(&period.key)?;
            let monday = NaiveDate::from_isoywd_opt(year, week, Weekday::Mon)?;
            let shifted = monday.checked_add_signed(Duration::weeks(i64::from(amount)))?;
            let iso = shifted.iso_week();
            Some(PlanPeriod {
                kind: PlanKind::Week,
                key: format!("{}-W{:02}", iso.year(), iso.week()),
            })
        }
        PlanKind::Month => {
            let (year, month) = parse_month_key(&period.key)?;
            let total = year
                .checked_mul(12)?
                .checked_add(month as i32 - 1)?
                .checked_add(amount)?;
            let shifted_year = total.div_euclid(12);
            let shifted_month = total.rem_euclid(12) + 1;
            Some(PlanPeriod {
                kind: PlanKind::Month,
                key: format!("{shifted_year:04}-{shifted_month:02}"),
            })
        }
        PlanKind::Year => {
            let year = period.key.parse::<i32>().ok()?.checked_add(amount)?;
            (1..=9999).contains(&year).then(|| PlanPeriod {
                kind: PlanKind::Year,
                key: format!("{year:04}"),
            })
        }
    }
}

pub fn parse_plan(path: &str, source: &str) -> Option<PlanDocument> {
    let period = period_from_plan_path(path)?;
    let mut headings = Vec::new();
    let mut checkboxes = Vec::new();
    let mut links = Vec::new();
    let mut current_heading: Option<String> = None;
    let mut fence: Option<char> = None;

    for (index, line) in source.lines().enumerate() {
        let line_number = index + 1;
        let trimmed = line.trim_start();
        if let Some(marker) = fence {
            if is_fence(trimmed, marker) {
                fence = None;
            }
            continue;
        }
        if trimmed.starts_with("```") {
            fence = Some('`');
            continue;
        }
        if trimmed.starts_with("~~~") {
            fence = Some('~');
            continue;
        }

        if let Some((level, text)) = heading_from_line(trimmed) {
            current_heading = Some(text.to_owned());
            headings.push(PlanHeading {
                level,
                text: text.to_owned(),
                line_number,
                anchor: heading_anchor(text),
            });
        }
        if let Some((checked, text)) = checkbox_from_line(trimmed) {
            checkboxes.push(PlanCheckbox {
                checked,
                text: text.to_owned(),
                line_number,
                heading: current_heading.clone(),
            });
        }
        extract_links(trimmed, line_number, &mut links);
    }

    Some(PlanDocument {
        period,
        path: path.replace('\\', "/"),
        source: source.to_owned(),
        headings,
        checkboxes,
        links,
    })
}

pub fn review_body(source: &str, kind: PlanKind) -> String {
    let heading = review_heading(kind);
    let lines: Vec<&str> = source.lines().collect();
    let Some(start) = lines.iter().rposition(|line| line.trim() == heading) else {
        return String::new();
    };
    let end = lines
        .iter()
        .enumerate()
        .skip(start + 1)
        .find(|(_, line)| {
            let trimmed = line.trim_start();
            trimmed.starts_with("# ") || trimmed.starts_with("## ")
        })
        .map_or(lines.len(), |(index, _)| index);
    lines[start + 1..end].join("\n").trim().to_owned()
}

pub fn upsert_review(source: &str, kind: PlanKind, body: &str) -> String {
    let heading = review_heading(kind);
    let mut lines: Vec<String> = source.lines().map(str::to_owned).collect();
    if let Some(start) = lines.iter().rposition(|line| line.trim() == heading) {
        let end = lines
            .iter()
            .enumerate()
            .skip(start + 1)
            .find(|(_, line)| {
                let trimmed = line.trim_start();
                trimmed.starts_with("# ") || trimmed.starts_with("## ")
            })
            .map_or(lines.len(), |(index, _)| index);
        lines.splice(start + 1..end, review_lines(body));
    } else {
        while lines.last().is_some_and(|line| line.is_empty()) {
            lines.pop();
        }
        if !lines.is_empty() {
            lines.push(String::new());
        }
        lines.push(heading.to_owned());
        lines.extend(review_lines(body));
    }
    let mut result = lines.join("\n");
    result.push('\n');
    result
}

pub fn normalize_checkbox_text(value: &str) -> String {
    value.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn review_lines(body: &str) -> Vec<String> {
    let mut result = vec![String::new()];
    result.extend(body.trim().lines().map(str::to_owned));
    result.push(String::new());
    result
}

fn review_heading(kind: PlanKind) -> &'static str {
    match kind {
        PlanKind::Week => "## 周复盘",
        PlanKind::Month => "## 月末复盘",
        PlanKind::Year => "## 年度复盘",
    }
}

fn valid_period(period: &PlanPeriod) -> bool {
    match period.kind {
        PlanKind::Week => parse_week_key(&period.key).is_some(),
        PlanKind::Month => parse_month_key(&period.key).is_some(),
        PlanKind::Year => period.key.len() == 4 && period.key.parse::<u16>().is_ok_and(|y| y > 0),
    }
}

fn parse_week_key(key: &str) -> Option<(i32, u32)> {
    if key.len() != 8 || &key[4..6] != "-W" {
        return None;
    }
    let year = key[..4].parse::<i32>().ok()?;
    let week = key[6..].parse::<u32>().ok()?;
    NaiveDate::from_isoywd_opt(year, week, Weekday::Mon).map(|_| (year, week))
}

fn parse_month_key(key: &str) -> Option<(i32, u32)> {
    if key.len() != 7 || key.as_bytes().get(4) != Some(&b'-') {
        return None;
    }
    let year = key[..4].parse::<i32>().ok()?;
    let month = key[5..].parse::<u32>().ok()?;
    NaiveDate::from_ymd_opt(year, month, 1).map(|_| (year, month))
}

fn heading_from_line(line: &str) -> Option<(u8, &str)> {
    if let Some(text) = line.strip_prefix("### ") {
        Some((3, text.trim()))
    } else {
        line.strip_prefix("## ").map(|text| (2, text.trim()))
    }
}

fn checkbox_from_line(line: &str) -> Option<(bool, &str)> {
    let tail = line.strip_prefix("- [")?;
    let checked = match tail.chars().next()? {
        ' ' => false,
        'x' | 'X' => true,
        _ => return None,
    };
    let text = tail.get(2..)?.strip_prefix(' ')?;
    Some((checked, text.trim()))
}

fn is_fence(line: &str, marker: char) -> bool {
    line.chars().take_while(|value| *value == marker).count() >= 3
}

fn heading_anchor(text: &str) -> String {
    let mut result = String::new();
    let mut dash = false;
    for ch in text.trim().chars().flat_map(char::to_lowercase) {
        if ch.is_alphanumeric() || ('\u{4e00}'..='\u{9fff}').contains(&ch) {
            result.push(ch);
            dash = false;
        } else if (ch.is_whitespace() || ch == '-') && !result.is_empty() && !dash {
            result.push('-');
            dash = true;
        }
    }
    result.trim_end_matches('-').to_owned()
}

fn extract_links(line: &str, line_number: usize, output: &mut Vec<PlanLink>) {
    let bytes = line.as_bytes();
    let mut cursor = 0usize;
    while cursor < bytes.len() {
        let Some(open_rel) = line[cursor..].find('[') else {
            break;
        };
        let open = cursor + open_rel;
        if open > 0 && bytes[open - 1] == b'!' {
            cursor = open + 1;
            continue;
        }
        let Some(close_rel) = line[open + 1..].find("](") else {
            break;
        };
        let close = open + 1 + close_rel;
        let target_start = close + 2;
        let Some(end_rel) = line[target_start..].find(')') else {
            break;
        };
        let end = target_start + end_rel;
        let text = &line[open + 1..close];
        let target = line[target_start..end].trim();
        if !text.is_empty() && !target.is_empty() {
            output.push(PlanLink {
                text: text.to_owned(),
                target: target.to_owned(),
                line_number,
            });
        }
        cursor = end + 1;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn paths_and_period_shifts_are_stable() {
        // Use a known ISO boundary.
        let week = PlanPeriod {
            kind: PlanKind::Week,
            key: "2020-W53".into(),
        };
        assert_eq!(plan_path(&week).unwrap(), "计划/周/2020-W53.md");
        assert_eq!(shift_period(&week, 1).unwrap().key, "2021-W01");
        let month = PlanPeriod {
            kind: PlanKind::Month,
            key: "2026-12".into(),
        };
        assert_eq!(shift_period(&month, 1).unwrap().key, "2027-01");
        assert!(period_from_plan_path("计划/周/2026-W99.md").is_none());
    }

    #[test]
    fn extracts_semantics_and_ignores_fences() {
        let source = "## 健康\n- [ ] 跑步 3 次\n[年度](计划/年/2026.md#健康)\n```md\n## 假标题\n- [x] 假任务\n```\n### 睡眠\n- [X] 早睡\n";
        let parsed = parse_plan("计划/周/2026-W33.md", source).unwrap();
        assert_eq!(parsed.headings.len(), 2);
        assert_eq!(parsed.checkboxes.len(), 2);
        assert_eq!(parsed.checkboxes[0].heading.as_deref(), Some("健康"));
        assert_eq!(parsed.links.len(), 1);
        assert_eq!(parsed.source, source);
    }

    #[test]
    fn review_block_is_updated_without_duplication() {
        let first = upsert_review("# 本周\n", PlanKind::Week, "做得不错");
        let second = upsert_review(&first, PlanKind::Week, "需要早睡");
        assert_eq!(second.matches("## 周复盘").count(), 1);
        assert_eq!(review_body(&second, PlanKind::Week), "需要早睡");
        assert!(!second.contains("做得不错"));
    }
}
