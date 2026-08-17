//! v0.5 period-plan Tauri capability.

use crate::document::{self, DocumentRef, SaveDocumentOutcome, SaveInput};
use crate::error::{CapabilityError, CommandResult};
use crate::file_fingerprint::{fingerprint_for_bytes, FileFingerprint};
use crate::vault::VaultState;
use crate::watch::{register_internal_write, WatchState};
use chrono::{Duration, NaiveDate, Weekday};
use lifescale_core::plan::{
    normalize_checkbox_text, parse_plan, plan_path, shift_period, PlanDocument, PlanKind,
    PlanPeriod,
};
use lifescale_core::{daily_card_path, markdown, MONTHLY_REPORT_DIR};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs;
use std::path::Path;
use tauri::State;

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanFile {
    pub document: PlanDocument,
    pub fingerprint: FileFingerprint,
    pub revision: u64,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LoadPlanInput {
    pub vault_id: String,
    pub period: PlanPeriod,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SavePlanInput {
    pub vault_id: String,
    pub period: PlanPeriod,
    pub source: String,
    pub expected_fingerprint: Option<FileFingerprint>,
    pub mutation_id: Option<String>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(
    tag = "kind",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum PlanSaveOutcome {
    Saved {
        plan: PlanFile,
        mutation_id: Option<String>,
    },
    ExternalConflict {
        disk_plan: PlanFile,
        attempted_source: String,
    },
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExecutionDay {
    pub date: String,
    pub completed: u32,
    pub total: u32,
    pub skipped: bool,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WeekExecution {
    pub completed: u32,
    pub total: u32,
    pub ratio: Option<f64>,
    pub days: Vec<ExecutionDay>,
    pub warning_dates: Vec<String>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WeekExecutionInput {
    pub vault_id: String,
    pub period: PlanPeriod,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct YearMonthSummary {
    pub month: u32,
    pub recorded_days: u32,
    pub completed: u32,
    pub total: u32,
    pub report_exists: bool,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct YearOverview {
    pub year: i32,
    pub months: Vec<YearMonthSummary>,
    pub completed: u32,
    pub total: u32,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YearOverviewInput {
    pub vault_id: String,
    pub year: i32,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanRangeSummaryInput {
    pub vault_id: String,
    pub periods: Vec<PlanPeriod>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanPeriodSummary {
    pub period: PlanPeriod,
    pub path: String,
    pub exists: bool,
    pub reviewed: bool,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RolloverInput {
    pub vault_id: String,
    pub source_period: PlanPeriod,
    pub selected_line_numbers: Vec<usize>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RolloverPreview {
    pub target_period: PlanPeriod,
    pub target_path: String,
    pub appended: Vec<String>,
    pub duplicates: Vec<String>,
    pub source_fingerprint: FileFingerprint,
    pub target_fingerprint: Option<FileFingerprint>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommitRolloverInput {
    pub vault_id: String,
    pub source_period: PlanPeriod,
    pub selected_line_numbers: Vec<usize>,
    pub expected_source_fingerprint: FileFingerprint,
    pub expected_target_fingerprint: Option<FileFingerprint>,
    pub mutation_id: Option<String>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(
    tag = "kind",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum RolloverOutcome {
    Saved {
        target: PlanFile,
        appended_count: usize,
        duplicate_count: usize,
    },
    Conflict {
        message: String,
    },
}

pub fn load_plan_logic(
    state: &VaultState,
    input: &LoadPlanInput,
) -> CommandResult<Option<PlanFile>> {
    let root = state.root_for(&input.vault_id)?;
    let path = valid_path(&input.period)?;
    let absolute = root.join(&path);
    if !absolute.exists() {
        return Ok(None);
    }
    plan_file(&absolute, &path).map(Some)
}

pub fn save_plan_logic(
    state: &VaultState,
    input: &SavePlanInput,
) -> CommandResult<PlanSaveOutcome> {
    let path = valid_path(&input.period)?;
    let outcome = document::save_document_logic(
        state,
        &SaveInput {
            vault_id: input.vault_id.clone(),
            r#ref: DocumentRef {
                path: path.clone(),
                kind: "plan".into(),
            },
            source: input.source.clone(),
            expected_revision: input
                .expected_fingerprint
                .as_ref()
                .map_or(0, |value| value.mtime_millis),
            expected_fingerprint: input.expected_fingerprint.clone(),
            mutation_id: input.mutation_id.clone(),
        },
    )?;
    match outcome {
        SaveDocumentOutcome::Saved {
            document,
            mutation_id,
        } => Ok(PlanSaveOutcome::Saved {
            plan: PlanFile {
                document: parse_plan(&path, &document.source).ok_or_else(plan_read_error)?,
                fingerprint: document.fingerprint.clone(),
                revision: document.revision,
            },
            mutation_id,
        }),
        SaveDocumentOutcome::ExternalConflict {
            disk_document,
            attempted_source,
        } => Ok(PlanSaveOutcome::ExternalConflict {
            disk_plan: PlanFile {
                document: parse_plan(&path, &disk_document.source).ok_or_else(plan_read_error)?,
                fingerprint: disk_document.fingerprint.clone(),
                revision: disk_document.revision,
            },
            attempted_source,
        }),
        SaveDocumentOutcome::UnsafeRoundtrip { .. } => Err(plan_write_error()),
    }
}

pub fn load_week_execution_logic(
    state: &VaultState,
    input: &WeekExecutionInput,
) -> CommandResult<WeekExecution> {
    if input.period.kind != PlanKind::Week {
        return Err(plan_read_error());
    }
    let root = state.root_for(&input.vault_id)?;
    let (year, week) = week_parts(&input.period.key).ok_or_else(plan_read_error)?;
    let monday =
        NaiveDate::from_isoywd_opt(year, week, Weekday::Mon).ok_or_else(plan_read_error)?;
    let mut days = Vec::new();
    let mut warning_dates = Vec::new();
    let mut completed = 0u32;
    let mut total = 0u32;
    for offset in 0..7 {
        let date = monday + Duration::days(offset);
        let key = date.format("%Y-%m-%d").to_string();
        let path = daily_card_path(&key);
        let absolute = root.join(&path);
        if !absolute.exists() {
            days.push(ExecutionDay {
                date: key,
                completed: 0,
                total: 0,
                skipped: false,
            });
            continue;
        }
        let source = fs::read_to_string(&absolute).map_err(|_| plan_read_error())?;
        if markdown::parse(&input.vault_id, &key, &path, &source, None).is_err() {
            warning_dates.push(key.clone());
            days.push(ExecutionDay {
                date: key,
                completed: 0,
                total: 0,
                skipped: true,
            });
            continue;
        }
        let (day_completed, day_total) = checkbox_counts(&source);
        completed += day_completed;
        total += day_total;
        days.push(ExecutionDay {
            date: key,
            completed: day_completed,
            total: day_total,
            skipped: false,
        });
    }
    Ok(WeekExecution {
        completed,
        total,
        ratio: (total > 0).then(|| f64::from(completed) / f64::from(total)),
        days,
        warning_dates,
    })
}

pub fn load_year_overview_logic(
    state: &VaultState,
    input: &YearOverviewInput,
) -> CommandResult<YearOverview> {
    if !(1..=9999).contains(&input.year) {
        return Err(plan_read_error());
    }
    let root = state.root_for(&input.vault_id)?;
    let mut months = Vec::new();
    let mut year_completed = 0u32;
    let mut year_total = 0u32;
    for month in 1..=12 {
        let first = NaiveDate::from_ymd_opt(input.year, month, 1).ok_or_else(plan_read_error)?;
        let last = if month == 12 {
            NaiveDate::from_ymd_opt(input.year, 12, 31)
        } else {
            NaiveDate::from_ymd_opt(input.year, month + 1, 1).and_then(|value| value.pred_opt())
        }
        .ok_or_else(plan_read_error)?;
        let mut date = first;
        let mut recorded_days = 0u32;
        let mut completed = 0u32;
        let mut total = 0u32;
        while date <= last {
            let key = date.format("%Y-%m-%d").to_string();
            let path = daily_card_path(&key);
            let absolute = root.join(&path);
            if absolute.exists() {
                let source = fs::read_to_string(&absolute).map_err(|_| plan_read_error())?;
                if markdown::parse(&input.vault_id, &key, &path, &source, None).is_ok() {
                    recorded_days += 1;
                    let counts = checkbox_counts(&source);
                    completed += counts.0;
                    total += counts.1;
                }
            }
            let Some(next) = date.succ_opt() else {
                break;
            };
            date = next;
        }
        year_completed += completed;
        year_total += total;
        months.push(YearMonthSummary {
            month,
            recorded_days,
            completed,
            total,
            report_exists: root
                .join(MONTHLY_REPORT_DIR)
                .join(format!("月度回顾-{}-{month:02}.md", input.year))
                .exists(),
        });
    }
    Ok(YearOverview {
        year: input.year,
        months,
        completed: year_completed,
        total: year_total,
    })
}

pub fn load_plan_range_summary_logic(
    state: &VaultState,
    input: &PlanRangeSummaryInput,
) -> CommandResult<Vec<PlanPeriodSummary>> {
    let root = state.root_for(&input.vault_id)?;
    input
        .periods
        .iter()
        .map(|period| {
            let path = valid_path(period)?;
            let absolute = root.join(&path);
            if !absolute.exists() {
                return Ok(PlanPeriodSummary {
                    period: period.clone(),
                    path,
                    exists: false,
                    reviewed: false,
                });
            }
            let file = plan_file(&absolute, &path)?;
            let review_heading = match period.kind {
                PlanKind::Week => "周复盘",
                PlanKind::Month => "月末复盘",
                PlanKind::Year => "年度复盘",
            };
            Ok(PlanPeriodSummary {
                period: period.clone(),
                path,
                exists: true,
                reviewed: file
                    .document
                    .headings
                    .iter()
                    .any(|heading| heading.level == 2 && heading.text == review_heading),
            })
        })
        .collect()
}

pub fn preview_rollover_logic(
    state: &VaultState,
    input: &RolloverInput,
) -> CommandResult<RolloverPreview> {
    if input.source_period.kind != PlanKind::Week {
        return Err(plan_read_error());
    }
    let root = state.root_for(&input.vault_id)?;
    let source_path = valid_path(&input.source_period)?;
    let source_absolute = root.join(&source_path);
    let source_file = plan_file(&source_absolute, &source_path)?;
    let target_period = shift_period(&input.source_period, 1).ok_or_else(plan_read_error)?;
    let target_path = valid_path(&target_period)?;
    let target_absolute = root.join(&target_path);
    let target = target_absolute
        .exists()
        .then(|| plan_file(&target_absolute, &target_path))
        .transpose()?;
    let selected: HashSet<usize> = input.selected_line_numbers.iter().copied().collect();
    let candidates: Vec<String> = source_file
        .document
        .checkboxes
        .iter()
        .filter(|item| !item.checked && selected.contains(&item.line_number))
        .map(|item| item.text.clone())
        .collect();
    let mut existing: HashSet<String> = target
        .as_ref()
        .map(|file| {
            file.document
                .checkboxes
                .iter()
                .map(|item| normalize_checkbox_text(&item.text))
                .collect()
        })
        .unwrap_or_default();
    let mut duplicates = Vec::new();
    let mut appended = Vec::new();
    for item in candidates {
        let normalized = normalize_checkbox_text(&item);
        if existing.insert(normalized) {
            appended.push(item);
        } else {
            duplicates.push(item);
        }
    }
    Ok(RolloverPreview {
        target_period,
        target_path,
        appended,
        duplicates,
        source_fingerprint: source_file.fingerprint,
        target_fingerprint: target.map(|file| file.fingerprint),
    })
}

pub fn commit_rollover_logic(
    state: &VaultState,
    input: &CommitRolloverInput,
) -> CommandResult<RolloverOutcome> {
    let preview = preview_rollover_logic(
        state,
        &RolloverInput {
            vault_id: input.vault_id.clone(),
            source_period: input.source_period.clone(),
            selected_line_numbers: input.selected_line_numbers.clone(),
        },
    )?;
    if preview.source_fingerprint != input.expected_source_fingerprint
        || preview.target_fingerprint != input.expected_target_fingerprint
    {
        return Ok(RolloverOutcome::Conflict {
            message: "计划文件已发生变化，请重新预览后再滚动".into(),
        });
    }
    let current = load_plan_logic(
        state,
        &LoadPlanInput {
            vault_id: input.vault_id.clone(),
            period: preview.target_period.clone(),
        },
    )?;
    let mut source = current
        .as_ref()
        .map(|value| value.document.source.clone())
        .unwrap_or_default();
    while source.ends_with('\n') {
        source.pop();
    }
    if !source.is_empty() && !preview.appended.is_empty() {
        source.push_str("\n\n");
    }
    for item in &preview.appended {
        source.push_str("- [ ] ");
        source.push_str(item);
        source.push('\n');
    }
    if preview.appended.is_empty() {
        if let Some(target) = current {
            return Ok(RolloverOutcome::Saved {
                target,
                appended_count: 0,
                duplicate_count: preview.duplicates.len(),
            });
        }
    }
    let saved = save_plan_logic(
        state,
        &SavePlanInput {
            vault_id: input.vault_id.clone(),
            period: preview.target_period,
            source,
            expected_fingerprint: input.expected_target_fingerprint.clone(),
            mutation_id: input.mutation_id.clone(),
        },
    )?;
    match saved {
        PlanSaveOutcome::Saved { plan, .. } => Ok(RolloverOutcome::Saved {
            target: plan,
            appended_count: preview.appended.len(),
            duplicate_count: preview.duplicates.len(),
        }),
        PlanSaveOutcome::ExternalConflict { .. } => Ok(RolloverOutcome::Conflict {
            message: "目标计划已发生变化，请重新预览后再滚动".into(),
        }),
    }
}

fn valid_path(period: &PlanPeriod) -> CommandResult<String> {
    plan_path(period).ok_or_else(plan_read_error)
}

fn plan_file(absolute: &Path, path: &str) -> CommandResult<PlanFile> {
    let source = fs::read_to_string(absolute).map_err(|_| plan_read_error())?;
    // 指纹基于刚读入的内容计算，避免 loadRangeSummary 每周期重复读盘。
    let fingerprint =
        fingerprint_for_bytes(absolute, source.as_bytes()).map_err(|_| plan_read_error())?;
    let revision = fingerprint.mtime_millis;
    Ok(PlanFile {
        document: parse_plan(path, &source).ok_or_else(plan_read_error)?,
        fingerprint,
        revision,
    })
}

fn week_parts(key: &str) -> Option<(i32, u32)> {
    if key.len() != 8 || &key[4..6] != "-W" {
        return None;
    }
    Some((key[..4].parse().ok()?, key[6..].parse().ok()?))
}

fn checkbox_counts(source: &str) -> (u32, u32) {
    let mut completed = 0u32;
    let mut total = 0u32;
    let mut fence: Option<char> = None;
    for line in source.lines() {
        let trimmed = line.trim_start();
        if let Some(marker) = fence {
            if trimmed.chars().take_while(|value| *value == marker).count() >= 3 {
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
        if let Some(tail) = trimmed.strip_prefix("- [") {
            match tail.chars().next() {
                Some(' ') => total += 1,
                Some('x' | 'X') => {
                    total += 1;
                    completed += 1;
                }
                _ => {}
            }
        }
    }
    (completed, total)
}

fn plan_read_error() -> CapabilityError {
    CapabilityError::new(
        "document_read_failed",
        "周期计划读取失败",
        "LifeScale 暂时无法读取该周期的计划文件。",
        "请重试；原文件不会被修改。",
        true,
    )
}

fn plan_write_error() -> CapabilityError {
    CapabilityError::new(
        "document_write_failed",
        "周期计划保存失败",
        "本次编辑未能写入计划文件。",
        "请保留当前内容并重试。",
        true,
    )
}

#[tauri::command]
pub fn load_plan_cmd(
    state: State<'_, VaultState>,
    input: LoadPlanInput,
) -> CommandResult<Option<PlanFile>> {
    load_plan_logic(state.inner(), &input)
}

#[tauri::command]
pub fn save_plan_cmd(
    state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    input: SavePlanInput,
) -> CommandResult<PlanSaveOutcome> {
    let outcome = save_plan_logic(state.inner(), &input)?;
    if let PlanSaveOutcome::Saved { plan, mutation_id } = &outcome {
        register_internal_write(
            watch_state.inner(),
            &plan.document.path,
            plan.fingerprint.clone(),
            mutation_id.clone(),
        );
    }
    Ok(outcome)
}

#[tauri::command]
pub fn load_week_execution_cmd(
    state: State<'_, VaultState>,
    input: WeekExecutionInput,
) -> CommandResult<WeekExecution> {
    load_week_execution_logic(state.inner(), &input)
}

#[tauri::command]
pub fn load_year_overview_cmd(
    state: State<'_, VaultState>,
    input: YearOverviewInput,
) -> CommandResult<YearOverview> {
    load_year_overview_logic(state.inner(), &input)
}

#[tauri::command]
pub fn load_plan_range_summary_cmd(
    state: State<'_, VaultState>,
    input: PlanRangeSummaryInput,
) -> CommandResult<Vec<PlanPeriodSummary>> {
    load_plan_range_summary_logic(state.inner(), &input)
}

#[tauri::command]
pub fn preview_rollover_cmd(
    state: State<'_, VaultState>,
    input: RolloverInput,
) -> CommandResult<RolloverPreview> {
    preview_rollover_logic(state.inner(), &input)
}

#[tauri::command]
pub fn commit_rollover_cmd(
    state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    input: CommitRolloverInput,
) -> CommandResult<RolloverOutcome> {
    let result = commit_rollover_logic(state.inner(), &input)?;
    if let RolloverOutcome::Saved { target, .. } = &result {
        register_internal_write(
            watch_state.inner(),
            &target.document.path,
            target.fingerprint.clone(),
            input.mutation_id,
        );
    }
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    fn state(root: &Path) -> VaultState {
        VaultState::for_test_with_current(root.join("registry.json"), "vault", root)
    }

    fn seed(root: &Path, relative: &str, source: &str) {
        let absolute = root.join(relative);
        fs::create_dir_all(absolute.parent().unwrap()).unwrap();
        fs::write(absolute, source).unwrap();
    }

    #[test]
    fn create_load_and_external_conflict_preserve_sources() {
        let root = tempdir().unwrap();
        let state = state(root.path());
        let period = PlanPeriod {
            kind: PlanKind::Week,
            key: "2026-W33".into(),
        };
        let saved = save_plan_logic(
            &state,
            &SavePlanInput {
                vault_id: "vault".into(),
                period: period.clone(),
                source: "自由正文\n".into(),
                expected_fingerprint: None,
                mutation_id: None,
            },
        )
        .unwrap();
        let PlanSaveOutcome::Saved { plan, .. } = saved else {
            panic!()
        };
        assert_eq!(plan.document.source, "自由正文\n");
        seed(root.path(), "计划/周/2026-W33.md", "外部版本\n");
        let conflict = save_plan_logic(
            &state,
            &SavePlanInput {
                vault_id: "vault".into(),
                period,
                source: "本地草稿\n".into(),
                expected_fingerprint: Some(plan.fingerprint),
                mutation_id: None,
            },
        )
        .unwrap();
        assert!(matches!(conflict, PlanSaveOutcome::ExternalConflict { .. }));
        assert_eq!(
            fs::read_to_string(root.path().join("计划/周/2026-W33.md")).unwrap(),
            "外部版本\n"
        );
    }

    #[test]
    fn rollover_deduplicates_and_crosses_iso_year() {
        let root = tempdir().unwrap();
        seed(root.path(), "计划/周/2020-W53.md", "- [ ] A\n- [ ] B\n");
        seed(root.path(), "计划/周/2021-W01.md", "- [ ] A\n");
        let state = state(root.path());
        let preview = preview_rollover_logic(
            &state,
            &RolloverInput {
                vault_id: "vault".into(),
                source_period: PlanPeriod {
                    kind: PlanKind::Week,
                    key: "2020-W53".into(),
                },
                selected_line_numbers: vec![1, 2],
            },
        )
        .unwrap();
        assert_eq!(preview.target_period.key, "2021-W01");
        assert_eq!(preview.duplicates, vec!["A"]);
        assert_eq!(preview.appended, vec!["B"]);
    }

    #[test]
    fn range_summary_reports_existence_and_standard_review_heading() {
        let root = tempdir().unwrap();
        seed(
            root.path(),
            "计划/月/2026-08.md",
            "# 八月计划\n\n## 月末复盘\n\n完成。\n",
        );
        let result = load_plan_range_summary_logic(
            &state(root.path()),
            &PlanRangeSummaryInput {
                vault_id: "vault".into(),
                periods: vec![
                    PlanPeriod {
                        kind: PlanKind::Month,
                        key: "2026-08".into(),
                    },
                    PlanPeriod {
                        kind: PlanKind::Month,
                        key: "2026-09".into(),
                    },
                ],
            },
        )
        .unwrap();

        assert!(result[0].exists);
        assert!(result[0].reviewed);
        assert!(!result[1].exists);
        assert!(!result[1].reviewed);
    }

    #[test]
    fn week_execution_counts_all_checkboxes_and_skips_malformed_days() {
        let root = tempdir().unwrap();
        let tasks = (0..10)
            .map(|index| {
                let mark = if index < 7 { "x" } else { " " };
                format!("- [{mark}] [工作] 任务 {index}")
            })
            .collect::<Vec<_>>()
            .join("\n");
        seed(
            root.path(),
            &daily_card_path("2020-12-28"),
            &format!(
                "# 2020-12-28\n\n## 今日重点\n\n## 今日日程\n{tasks}\n\n## 快速记录\n\n## 今日复盘\n"
            ),
        );
        seed(
            root.path(),
            &daily_card_path("2020-12-29"),
            "损坏的每日卡片\n- [x] 不应计入\n",
        );

        let result = load_week_execution_logic(
            &state(root.path()),
            &WeekExecutionInput {
                vault_id: "vault".into(),
                period: PlanPeriod {
                    kind: PlanKind::Week,
                    key: "2020-W53".into(),
                },
            },
        )
        .unwrap();

        assert_eq!((result.completed, result.total), (7, 10));
        assert_eq!(result.ratio, Some(0.7));
        assert_eq!(result.warning_dates, vec!["2020-12-29"]);
        assert!(result.days[1].skipped);
    }
}
