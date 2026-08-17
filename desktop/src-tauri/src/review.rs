//! Calendar-review adapter: implements `CalendarReviewPort` over structured
//! formal daily records, aggregates day/week/month statistics, conflict and
//! regularity analysis, and assembles weekly/monthly report Markdown.
//!
//! Report files land under 「我的记录」 (weekly/monthly), via the shared
//! `lifescale_core::paths` constants.
#![cfg_attr(not(test), allow(dead_code))]

use crate::error::{CapabilityError, CommandResult};
use crate::vault::VaultState;
use chrono::{Datelike, NaiveDate, Weekday};
use lifescale_core::{
    DailyRecordStore, ProjectionStatus, RecordStatus, MONTHLY_REPORT_DIR, WEEKLY_REPORT_DIR,
};
use serde::{Deserialize, Serialize};
use std::{collections::HashMap, fs, path::Path};
use tauri::State;

const REVIEW_WEEK_DIR: &str = WEEKLY_REPORT_DIR;
const REVIEW_MONTH_DIR: &str = MONTHLY_REPORT_DIR;

// -- Domain types mirroring `src/domain/model.ts` ----------------------------

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ReportKind {
    Week,
    Month,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentRef {
    pub path: String,
    pub kind: &'static str,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FormalSchedule {
    pub id: String,
    pub content: String,
    pub time: Option<FormalScheduleTime>,
    pub category: String,
    pub is_focus: bool,
}

#[derive(Clone, Debug, Serialize)]
#[serde(tag = "mode", rename_all = "lowercase")]
pub enum FormalScheduleTime {
    Point { at: String },
    Range { start: String, end: String },
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FormalDailyCard {
    pub date: String,
    pub r#ref: DocumentRef,
    pub priorities: Vec<String>,
    pub schedules: Vec<FormalSchedule>,
    pub quick_notes: Vec<String>,
    pub review: Vec<String>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum ReviewDayState {
    Record {
        date: String,
        card: FormalDailyCard,
        pending_status: Option<&'static str>,
    },
    Empty {
        date: String,
        pending_status: Option<&'static str>,
    },
    /// Reserved variants of the serialized `ReviewDayState` union. The structured
    /// calendar path currently produces only `Record`/`Empty`; these remain part
    /// of the cross-layer contract (the frontend union type still lists them).
    #[allow(dead_code)]
    Unreadable {
        date: String,
        path: String,
        message: String,
    },
    #[allow(dead_code)]
    Malformed {
        date: String,
        r#ref: DocumentRef,
        message: String,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum ReviewCategory {
    Important,
    Work,
    Study,
    Life,
    Inspiration,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CategoryStat {
    pub category: ReviewCategory,
    pub count: u32,
    pub percentage: Option<u32>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewConflict {
    pub id: String,
    pub date: String,
    pub time: String,
    pub schedules: Vec<ConflictSchedule>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ConflictSchedule {
    pub id: String,
    pub content: String,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OccupancyPattern {
    pub id: String,
    pub time: String,
    pub category: ReviewCategory,
    pub start_date: String,
    pub end_date: String,
    pub dates: Vec<String>,
    pub schedules: Vec<PatternSchedule>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PatternSchedule {
    pub date: String,
    pub content: String,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewRange {
    pub start_date: String,
    pub end_date: String,
    pub days: Vec<ReviewDayState>,
    pub stats: Vec<CategoryStat>,
    pub conflicts: Vec<ReviewConflict>,
    pub patterns: Vec<OccupancyPattern>,
    pub pending_count: u32,
    pub complete: bool,
    pub weekly_report: Option<DocumentRef>,
    pub monthly_report: Option<DocumentRef>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum GenerateReportOutcome {
    Created {
        report: DocumentRef,
        message: String,
    },
    OpenedExisting {
        report: DocumentRef,
        message: String,
    },
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LoadRangeInput {
    pub vault_id: String,
    pub start_date: String,
    pub end_date: String,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GenerateReportInput {
    pub vault_id: String,
    pub kind: ReportKind,
    pub anchor_date: String,
    pub overwrite: bool,
}

const REVIEW_CATEGORY_LABELS: [(ReviewCategory, &str); 5] = [
    (ReviewCategory::Important, "重要"),
    (ReviewCategory::Work, "工作"),
    (ReviewCategory::Study, "学习"),
    (ReviewCategory::Life, "生活"),
    (ReviewCategory::Inspiration, "灵感/待办"),
];

/// Canonical calendar query over structured daily records (the only path after
/// R-100 removed the legacy Markdown-parsing helper).
pub fn load_range_structured_logic(
    state: &VaultState,
    input: &LoadRangeInput,
) -> CommandResult<ReviewRange> {
    let root = state.root_for(&input.vault_id)?;
    let store = DailyRecordStore::open_for_vault(
        &root,
        Some(&input.vault_id),
        Some(state.install_device_id()),
    )
    .map_err(|_| {
        CapabilityError::new(
            "workspace_load_failed",
            "历史记录加载失败",
            "LifeScale 暂时无法读取结构化历史记录。",
            "请重试；原 Markdown 文件没有被修改。",
            true,
        )
    })?;
    let start = parse_date(&input.start_date)?;
    let end = parse_date(&input.end_date)?;
    let formalized = store
        .list_formalized(&input.vault_id, &input.start_date, &input.end_date)
        .map_err(|_| CapabilityError::workspace_load_failed())?;
    let by_date: HashMap<_, _> = formalized
        .into_iter()
        .map(|record| (record.date.clone(), record))
        .collect();

    let mut days = Vec::new();
    let mut cards = Vec::new();
    let mut pending_count = 0u32;
    let complete = true;
    let mut current = start;
    while current <= end {
        let date = to_date_key(current);
        if let Some(record) = by_date.get(&date) {
            let pending = match record.projection_status {
                ProjectionStatus::Clean => None,
                ProjectionStatus::Pending | ProjectionStatus::Failed => Some("pending_update"),
            };
            if pending.is_some() {
                pending_count += 1;
            }
            let card = formal_card_from_record(record);
            cards.push(card.clone());
            days.push(ReviewDayState::Record {
                date,
                card,
                pending_status: pending,
            });
        } else {
            let loaded = store
                .load(&input.vault_id, &date)
                .map_err(|_| CapabilityError::workspace_load_failed())?;
            let pending = if loaded.status == RecordStatus::Draft && loaded.revision > 0 {
                pending_count += 1;
                Some("draft")
            } else {
                None
            };
            days.push(ReviewDayState::Empty {
                date,
                pending_status: pending,
            });
        }
        current = current.succ_opt().unwrap_or(end);
    }
    Ok(ReviewRange {
        start_date: input.start_date.clone(),
        end_date: input.end_date.clone(),
        stats: category_stats(&cards),
        conflicts: detect_conflicts(&cards),
        patterns: detect_patterns(&cards),
        days,
        pending_count,
        complete,
        weekly_report: existing_report_ref(&root, ReportKind::Week, &input.start_date),
        monthly_report: existing_report_ref(&root, ReportKind::Month, &input.start_date),
    })
}

fn formal_card_from_record(record: &lifescale_core::DailyRecord) -> FormalDailyCard {
    let schedules = record
        .schedules
        .iter()
        .map(|item| FormalSchedule {
            id: item.id.clone(),
            content: item.content.clone(),
            time: match item.time.get("mode").and_then(serde_json::Value::as_str) {
                Some("point") => item
                    .time
                    .get("at")
                    .and_then(serde_json::Value::as_str)
                    .map(|at| FormalScheduleTime::Point { at: at.to_owned() }),
                Some("range") => Some(FormalScheduleTime::Range {
                    start: item
                        .time
                        .get("start")
                        .and_then(serde_json::Value::as_str)
                        .unwrap_or_default()
                        .to_owned(),
                    end: item
                        .time
                        .get("end")
                        .and_then(serde_json::Value::as_str)
                        .unwrap_or_default()
                        .to_owned(),
                }),
                _ => None,
            },
            category: item.category.clone(),
            is_focus: item.is_focus,
        })
        .collect();
    FormalDailyCard {
        date: record.date.clone(),
        r#ref: DocumentRef {
            path: record.artifact_path.clone(),
            kind: "daily_card",
        },
        priorities: record
            .schedules
            .iter()
            .filter(|item| item.is_focus)
            .map(|item| item.content.clone())
            .collect(),
        schedules,
        quick_notes: record
            .quick_notes
            .iter()
            .map(|note| format!("{} ({})", note.content, note.created_at))
            .collect(),
        review: if record.review.content.trim().is_empty() {
            Vec::new()
        } else {
            vec![record.review.content.clone()]
        },
    }
}

// =========================================================================
// generate_report (structured)
// =========================================================================

/// Canonical report assembly over structured daily records (the only path after
/// R-100 removed the legacy Markdown-parsing helper).
pub fn generate_report_structured_logic(
    state: &VaultState,
    input: &GenerateReportInput,
) -> CommandResult<GenerateReportOutcome> {
    let root = state.root_for(&input.vault_id)?;
    let report_relative = report_path(input.kind, &input.anchor_date);
    let report_abs = root.join(&report_relative);
    let kind_str = match input.kind {
        ReportKind::Week => "weekly_report",
        ReportKind::Month => "monthly_report",
    };
    if report_abs.exists() && !input.overwrite {
        return Ok(GenerateReportOutcome::OpenedExisting {
            report: DocumentRef {
                path: report_relative,
                kind: kind_str,
            },
            message: match input.kind {
                ReportKind::Week => "本周周报已存在，已打开现有周报".to_owned(),
                ReportKind::Month => "本月月报已存在，已打开现有月报".to_owned(),
            },
        });
    }
    let bounds = report_bounds(input.kind, &input.anchor_date)?;
    let start = to_date_key(bounds.start);
    let end = to_date_key(bounds.end);
    let store = DailyRecordStore::open_for_vault(
        &root,
        Some(&input.vault_id),
        Some(state.install_device_id()),
    )
    .map_err(|_| CapabilityError::workspace_load_failed())?;
    let cards: Vec<FormalDailyCard> = store
        .list_formalized(&input.vault_id, &start, &end)
        .map_err(|_| CapabilityError::workspace_load_failed())?
        .iter()
        .map(formal_card_from_record)
        .collect();
    if cards.is_empty() {
        return Err(CapabilityError::report_no_records());
    }
    let source = render_report_source(input.kind, &input.anchor_date, &bounds, &cards);
    if let Some(parent) = report_abs.parent() {
        fs::create_dir_all(parent).map_err(|_| CapabilityError::report_write_failed())?;
    }
    write_atomic_text(&report_abs, &source).map_err(|_| CapabilityError::report_write_failed())?;
    Ok(GenerateReportOutcome::Created {
        report: DocumentRef {
            path: report_relative,
            kind: kind_str,
        },
        message: match input.kind {
            ReportKind::Week => "周报已生成".to_owned(),
            ReportKind::Month => "月报已生成".to_owned(),
        },
    })
}

fn render_report_source(
    kind: ReportKind,
    anchor: &str,
    bounds: &DateBounds,
    cards: &[FormalDailyCard],
) -> String {
    let cards_by_date: HashMap<&str, &FormalDailyCard> =
        cards.iter().map(|c| (c.date.as_str(), c)).collect();
    let stats = category_stats(cards);
    let title = match kind {
        ReportKind::Week => {
            let iso = iso_week(parse_date(anchor).unwrap());
            format!("周报 W{:02} · {}", iso.1, iso.0)
        }
        ReportKind::Month => format!("月度回顾 {}", &anchor[..7]),
    };
    let start_key = to_date_key(bounds.start);
    let end_key = to_date_key(bounds.end);
    let mut out = String::new();
    out.push_str(&format!(
        "# {title}\n\n范围：{start_key} 至 {end_key}\n\n## 分类统计\n\n"
    ));
    for stat in &stats {
        let label = REVIEW_CATEGORY_LABELS
            .iter()
            .find(|(c, _)| *c == stat.category)
            .map(|(_, l)| *l)
            .unwrap_or("其它");
        let pct = match stat.percentage {
            Some(p) => format!("（{p}%）"),
            None => String::new(),
        };
        out.push_str(&format!("- {label}：{}{pct}\n", stat.count));
    }
    out.push('\n');
    let mut current = bounds.start;
    while current <= bounds.end {
        let date_key = to_date_key(current);
        out.push_str(&format!("## {date_key}\n\n"));
        match cards_by_date.get(date_key.as_str()) {
            Some(card) => {
                for priority in &card.priorities {
                    out.push_str(&format!("- 重点：{priority}\n"));
                }
                for schedule in &card.schedules {
                    out.push_str(&format!("- 日程：{}\n", schedule.content));
                }
                out.push('\n');
            }
            None => {
                out.push_str("本日无记录\n\n");
            }
        }
        current = current.succ_opt().unwrap_or(bounds.end);
    }
    out
}

// =========================================================================
// statistics, conflicts, patterns
// =========================================================================

fn schedule_start(schedule: &FormalSchedule) -> Option<String> {
    match &schedule.time {
        Some(FormalScheduleTime::Point { at }) => Some(at.clone()),
        Some(FormalScheduleTime::Range { start, .. }) => Some(start.clone()),
        None => None,
    }
}

fn review_category_for(schedule: &FormalSchedule) -> ReviewCategory {
    match schedule.category.as_str() {
        "work" => ReviewCategory::Work,
        "study" => ReviewCategory::Study,
        "life" => ReviewCategory::Life,
        "important" => ReviewCategory::Important,
        _ => ReviewCategory::Inspiration,
    }
}

fn category_stats(cards: &[FormalDailyCard]) -> Vec<CategoryStat> {
    let mut counts: [u32; 5] = [0, 0, 0, 0, 0];
    let index = |c: ReviewCategory| -> usize {
        match c {
            ReviewCategory::Important => 0,
            ReviewCategory::Work => 1,
            ReviewCategory::Study => 2,
            ReviewCategory::Life => 3,
            ReviewCategory::Inspiration => 4,
        }
    };
    for card in cards {
        for schedule in &card.schedules {
            counts[index(review_category_for(schedule))] += 1;
        }
    }
    let total: u32 = counts.iter().sum();
    let order = [
        ReviewCategory::Important,
        ReviewCategory::Work,
        ReviewCategory::Study,
        ReviewCategory::Life,
        ReviewCategory::Inspiration,
    ];
    order
        .iter()
        .map(|&cat| {
            let count = counts[index(cat)];
            CategoryStat {
                category: cat,
                count,
                percentage: (count * 100).checked_div(total),
            }
        })
        .collect()
}

/// Same date + same explicit start time with ≥2 schedules → conflict (R-018).
fn detect_conflicts(cards: &[FormalDailyCard]) -> Vec<ReviewConflict> {
    let mut groups: HashMap<(String, String), Vec<(String, String)>> = HashMap::new();
    let mut order: Vec<(String, String)> = Vec::new();
    for card in cards {
        for schedule in &card.schedules {
            let Some(time) = schedule_start(schedule) else {
                continue;
            };
            if schedule.content.trim().is_empty() {
                continue;
            }
            let key = (card.date.clone(), time.clone());
            if !groups.contains_key(&key) {
                order.push(key.clone());
            }
            groups
                .entry(key)
                .or_default()
                .push((schedule.id.clone(), schedule.content.clone()));
        }
    }
    order
        .into_iter()
        .filter_map(|(date, time)| {
            let items = groups.remove(&(date.clone(), time.clone()))?;
            if items.len() < 2 {
                return None;
            }
            Some(ReviewConflict {
                id: format!("conflict-{date}::{time}"),
                date,
                time,
                schedules: items
                    .into_iter()
                    .map(|(id, content)| ConflictSchedule { id, content })
                    .collect(),
            })
        })
        .collect()
}

/// Same explicit start time + same category on ≥3 consecutive natural days.
fn detect_patterns(cards: &[FormalDailyCard]) -> Vec<OccupancyPattern> {
    // group by (time, category).
    let mut groups: HashMap<(String, ReviewCategory), Vec<(NaiveDate, String)>> = HashMap::new();
    for card in cards {
        let Ok(date) = parse_date(&card.date) else {
            continue;
        };
        for schedule in &card.schedules {
            let Some(time) = schedule_start(schedule) else {
                continue;
            };
            let category = review_category_for(schedule);
            groups
                .entry((time, category))
                .or_default()
                .push((date, schedule.content.clone()));
        }
    }
    let mut patterns = Vec::new();
    for ((time, category), mut entries) in groups {
        entries.sort_by_key(|(d, _)| *d);
        let mut sequence: Vec<(NaiveDate, String)> = Vec::new();
        for (date, content) in entries {
            if let Some(last) = sequence.last() {
                if last.0.succ_opt() != Some(date) {
                    flush_sequence(&time, category, &sequence, &mut patterns);
                    sequence.clear();
                }
            }
            sequence.push((date, content));
        }
        flush_sequence(&time, category, &sequence, &mut patterns);
    }
    patterns.sort_by(|a, b| a.start_date.cmp(&b.start_date));
    patterns
}

fn flush_sequence(
    time: &str,
    category: ReviewCategory,
    sequence: &[(NaiveDate, String)],
    patterns: &mut Vec<OccupancyPattern>,
) {
    if sequence.len() < 3 {
        return;
    }
    let start = sequence.first().unwrap().0;
    let end = sequence.last().unwrap().0;
    patterns.push(OccupancyPattern {
        id: format!("pattern-{time}-{category:?}-{}", to_date_key(start)),
        time: time.to_owned(),
        category,
        start_date: to_date_key(start),
        end_date: to_date_key(end),
        dates: sequence.iter().map(|(d, _)| to_date_key(*d)).collect(),
        schedules: sequence
            .iter()
            .map(|(d, c)| PatternSchedule {
                date: to_date_key(*d),
                content: c.clone(),
            })
            .collect(),
    });
}

// =========================================================================
// date helpers (ISO week, month bounds, day iteration)
// =========================================================================

struct DateBounds {
    start: NaiveDate,
    end: NaiveDate,
}

fn parse_date(value: &str) -> CommandResult<NaiveDate> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| CapabilityError::workspace_load_failed())
}

fn to_date_key(date: NaiveDate) -> String {
    format!("{:04}-{:02}-{:02}", date.year(), date.month(), date.day())
}

fn report_path(kind: ReportKind, anchor: &str) -> String {
    match kind {
        ReportKind::Week => {
            let date =
                parse_date(anchor).unwrap_or_else(|_| NaiveDate::from_ymd_opt(1970, 1, 1).unwrap());
            let (year, week) = iso_week(date);
            format!("{REVIEW_WEEK_DIR}/周报-W{:02}-{year}.md", week)
        }
        ReportKind::Month => {
            let month = &anchor[..7];
            format!("{REVIEW_MONTH_DIR}/月度回顾-{month}.md")
        }
    }
}

fn report_bounds(kind: ReportKind, anchor: &str) -> CommandResult<DateBounds> {
    let date = parse_date(anchor)?;
    match kind {
        ReportKind::Week => {
            let start = start_of_iso_week(date);
            let end = start + chrono::Duration::days(6);
            Ok(DateBounds { start, end })
        }
        ReportKind::Month => {
            let start = NaiveDate::from_ymd_opt(date.year(), date.month(), 1)
                .ok_or_else(CapabilityError::workspace_load_failed)?;
            let next_month = if date.month() == 12 {
                NaiveDate::from_ymd_opt(date.year() + 1, 1, 1)
            } else {
                NaiveDate::from_ymd_opt(date.year(), date.month() + 1, 1)
            }
            .ok_or_else(CapabilityError::workspace_load_failed)?;
            let end = next_month.pred_opt().unwrap_or(start);
            Ok(DateBounds { start, end })
        }
    }
}

/// Monday-based start of the ISO week containing `date`.
fn start_of_iso_week(date: NaiveDate) -> NaiveDate {
    let weekday = date.weekday();
    let offset = match weekday {
        Weekday::Mon => 0,
        Weekday::Tue => 1,
        Weekday::Wed => 2,
        Weekday::Thu => 3,
        Weekday::Fri => 4,
        Weekday::Sat => 5,
        Weekday::Sun => 6,
    };
    date - chrono::Duration::days(offset)
}

/// ISO-8601 week number and the year that week belongs to.
fn iso_week(date: NaiveDate) -> (i32, u32) {
    let iso = date.iso_week();
    (iso.year(), iso.week())
}

fn existing_report_ref(root: &Path, kind: ReportKind, anchor: &str) -> Option<DocumentRef> {
    let relative = report_path(kind, anchor);
    if root.join(&relative).exists() {
        Some(DocumentRef {
            path: relative,
            kind: match kind {
                ReportKind::Week => "weekly_report",
                ReportKind::Month => "monthly_report",
            },
        })
    } else {
        None
    }
}

// =========================================================================
// atomic write (generic text)
// =========================================================================

fn write_atomic_text(target: &Path, contents: &str) -> std::io::Result<()> {
    let parent = target.parent().unwrap_or(Path::new("."));
    let tmp = parent.join(format!(".lifescale-write-{}.tmp", uuid::Uuid::new_v4()));
    if let Err(e) = fs::write(&tmp, contents) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    if fs::rename(&tmp, target).is_err() {
        if fs::copy(&tmp, target).is_err() {
            let _ = fs::remove_file(&tmp);
            return Err(std::io::Error::other("report rename and copy both failed"));
        }
        let _ = fs::remove_file(&tmp);
    }
    Ok(())
}

// =========================================================================
// Tauri commands
// =========================================================================

#[tauri::command]
pub fn load_range_cmd(
    state: State<'_, VaultState>,
    input: LoadRangeInput,
) -> CommandResult<ReviewRange> {
    load_range_structured_logic(state.inner(), &input)
}

#[tauri::command]
pub fn generate_report_cmd(
    state: State<'_, VaultState>,
    input: GenerateReportInput,
) -> CommandResult<GenerateReportOutcome> {
    generate_report_structured_logic(state.inner(), &input)
}

// =========================================================================
// tests
// =========================================================================

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso_week_handles_cross_year() {
        // 2020-12-31 is Thursday → ISO week 53 of 2020.
        let date = NaiveDate::from_ymd_opt(2020, 12, 31).unwrap();
        let (year, week) = iso_week(date);
        assert_eq!(year, 2020);
        assert_eq!(week, 53);
    }
}
