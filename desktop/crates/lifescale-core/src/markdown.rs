//! Clean-Markdown codec for daily cards (R-104).
//!
//! The daily card `.md` is a *user asset*: it must read as standard Markdown in
//! any editor. R-104 removes every piece of internal metadata that older
//! versions embedded — YAML frontmatter, `<!-- lifescale:... -->` anchor
//! comments, quick-note timestamp suffixes, and `unmanaged` region markers.
//!
//! Clean files do not embed internal identity. Record and child identities are
//! derived deterministically from path, semantic content and duplicate ordinal,
//! so deleting SQLite and rebuilding from Markdown preserves identity. `parse`
//! still reads legacy embedded metadata for migration compatibility.

use crate::{DailyRecord, ProjectionStatus, RecordStatus, ReviewProgress, ScheduleItem};
use serde_json::Value;
use std::collections::HashMap;

const SECTION_PRIORITIES: &str = "## 今日重点";
const SECTION_SCHEDULES: &str = "## 今日日程";
const SECTION_NOTES: &str = "## 快速记录";
const SECTION_REVIEW: &str = "## 今日复盘";
/// Legacy compatibility delimiter for vaults that already contain trailing
/// Markdown. New identity and cache logic never depend on this tail.
const FREE_ZONE_DIVIDER: &str = "---";
// Legacy markers retained only for backward-compatible parsing of v0.1.0–v0.1.3
// files; `render` never emits them anymore.
const UNMANAGED_START: &str = "<!-- lifescale:unmanaged:start -->";
const UNMANAGED_END: &str = "<!-- lifescale:unmanaged:end -->";

/// Map a stored category (`work`/`study`/`life`) to the Chinese label shown in
/// the Markdown file (R104-2). Already-Chinese or unknown values pass through.
fn category_to_label(category: &str) -> &str {
    match category {
        "work" => "工作",
        "study" => "学习",
        "life" => "生活",
        _ => category,
    }
}

/// Map a parsed bracket label back to the stored category, accepting both the
/// Chinese label and the legacy English value (R104-8).
fn label_to_category(label: &str) -> String {
    match label {
        "工作" | "work" => "work".to_owned(),
        "学习" | "study" => "study".to_owned(),
        "生活" | "life" => "life".to_owned(),
        other => other.to_owned(),
    }
}

/// Render a daily record to clean Markdown. Emits NO frontmatter, NO anchor
/// comments, NO quick-note timestamp suffix, NO unmanaged markers (R104-1).
pub fn render(record: &DailyRecord) -> String {
    let mut source = format!("# {}\n\n", record.date);
    // 今日重点 (focus schedule items as checkboxes).
    source.push_str(SECTION_PRIORITIES);
    source.push('\n');
    for item in record.schedules.iter().filter(|item| item.is_focus) {
        let check = if item.completed { "x" } else { " " };
        source.push_str(&format!("- [{check}] {}\n", item.content));
    }
    source.push('\n');
    // 今日日程
    source.push_str(SECTION_SCHEDULES);
    source.push('\n');
    for item in &record.schedules {
        source.push_str(&render_schedule(item));
        source.push('\n');
    }
    source.push('\n');
    // 快速记录 (no anchor, no timestamp suffix).
    source.push_str(SECTION_NOTES);
    source.push('\n');
    for note in &record.quick_notes {
        source.push_str(&format!("- {}\n", note.content));
    }
    source.push('\n');
    // 今日复盘
    source.push_str(SECTION_REVIEW);
    source.push('\n');
    source.push_str(record.review.content.trim());
    source.push('\n');
    // Free zone: standard `---` rule, only when the user has tail content.
    let unmanaged = record.unmanaged_markdown.trim();
    if !unmanaged.is_empty() {
        source.push('\n');
        source.push_str(FREE_ZONE_DIVIDER);
        source.push('\n');
        source.push_str(unmanaged);
        source.push('\n');
    }
    source
}

fn render_schedule(item: &ScheduleItem) -> String {
    let suffix = match item.time.get("mode").and_then(Value::as_str) {
        Some("range") => format!(
            " @ {} - {}",
            item.time
                .get("start")
                .and_then(Value::as_str)
                .unwrap_or_default(),
            item.time
                .get("end")
                .and_then(Value::as_str)
                .unwrap_or_default()
        ),
        Some("point") => format!(
            " @ {}",
            item.time
                .get("at")
                .and_then(Value::as_str)
                .unwrap_or_default()
        ),
        _ => String::new(),
    };
    let label = category_to_label(&item.category);
    // Tasks render as `- [ ] [工作] content` / `- [x] [工作] content`.
    // Records render as `- [生活] content` (no check prefix), matching standard
    // Markdown where a plain list item is not a checkable task (R-103).
    if item.kind == "record" {
        format!("- [{label}] {}{suffix}", item.content)
    } else {
        let check = if item.completed { "x" } else { " " };
        format!("- [{check}] [{label}] {}{suffix}", item.content)
    }
}

/// Parse a daily-card Markdown source into a `DailyRecord`. Accepts BOTH the
/// clean format (v0.1.4+, no embedded metadata) and the legacy format
/// (v0.1.0–v0.1.3, with frontmatter + anchor comments + timestamp suffixes) so
/// existing vaults migrate transparently (R104-5, R104-10).
///
/// R-106: validates the template structure before extracting data. On failure
/// returns an error string containing the file path and the specific problem,
/// so the caller can surface it to the user (R106-3). A single file's parse
/// failure does not affect other files (R106-4) — the caller skips the failed
/// file and continues.
pub fn parse(
    vault_id: &str,
    date: &str,
    path: &str,
    source: &str,
    fallback_id: Option<&str>,
) -> Result<DailyRecord, String> {
    // R106-2: file-level validation — date must be YYYY-MM-DD.
    if chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d").is_err() {
        return Err(format!(
            "文件 {path} 对应的日期「{date}」格式无效，应为 YYYY-MM-DD"
        ));
    }
    let normalized = source
        .replace("## 1. 今日重点", SECTION_PRIORITIES)
        .replace("## 2. 今日日程", SECTION_SCHEDULES)
        .replace("## 3. 快速记录", SECTION_NOTES)
        .replace("## 4. 今日复盘", SECTION_REVIEW);
    // R106-2: title-level validation — all four headings must be present.
    let headings = [
        SECTION_PRIORITIES,
        SECTION_SCHEDULES,
        SECTION_NOTES,
        SECTION_REVIEW,
    ];
    for heading in headings {
        if !normalized.contains(heading) {
            return Err(format!("文件 {path} 缺少必需标题「{heading}」"));
        }
    }
    // R106-2: order-level validation — headings must appear in fixed order.
    validate_heading_order(&normalized, path)?;
    // R106-2: consistency-level — the # date heading should match the file date.
    if let Some(heading_date) = extract_date_heading(&normalized) {
        if heading_date != date {
            return Err(format!(
                "文件 {path} 标题日期「{heading_date}」与文件名日期「{date}」不一致"
            ));
        }
    }
    let schedules_body = section(&normalized, SECTION_SCHEDULES, SECTION_NOTES)?;
    let notes_body = section(&normalized, SECTION_NOTES, SECTION_REVIEW)?;
    let review_body = section_to_freezone_or_end(&normalized, SECTION_REVIEW)?;
    let unmanaged_markdown = unmanaged_section(&normalized)?;
    let focus_body = section(&normalized, SECTION_PRIORITIES, SECTION_SCHEDULES)?;
    let focus_texts: Vec<String> = focus_body.lines().filter_map(parse_checkbox_text).collect();
    let focus_ids = focus_body
        .lines()
        .filter_map(|line| marker_id(line, "schedule"))
        .collect::<Vec<_>>();
    let schedules = parse_schedules(path, schedules_body, &focus_ids, &focus_texts);
    let quick_notes = parse_notes(path, notes_body);
    Ok(DailyRecord {
        // Legacy files carry the id in frontmatter; clean files derive it from
        // the caller-supplied fallback (the SQLite `daily_records.id`).
        id: frontmatter_value(source, "lifescale_record_id")
            .or_else(|| fallback_id.map(ToOwned::to_owned))
            .unwrap_or_else(|| derived_id(path, "record", date, 0)),
        vault_id: vault_id.to_owned(),
        date: date.to_owned(),
        schedules,
        quick_notes,
        review: ReviewProgress {
            content: review_body.trim().to_owned(),
            completed: true,
        },
        status: RecordStatus::Formalized,
        formalized_at: None,
        last_saved_at: None,
        revision: frontmatter_value(source, "lifescale_revision")
            .and_then(|value| value.parse().ok())
            .unwrap_or(0),
        artifact_path: path.to_owned(),
        projection_status: ProjectionStatus::Clean,
        projected_revision: None,
        projection_error: None,
        unmanaged_markdown,
    })
}

/// R106-2: verify the four section headings appear in the correct order
/// (今日重点 → 今日日程 → 快速记录 → 今日复盘). Returns Err with the file
/// path and the out-of-order pair if any heading precedes its predecessor.
fn validate_heading_order(source: &str, path: &str) -> Result<(), String> {
    let positions: Vec<Option<usize>> = [
        SECTION_PRIORITIES,
        SECTION_SCHEDULES,
        SECTION_NOTES,
        SECTION_REVIEW,
    ]
    .iter()
    .map(|h| source.find(h))
    .collect();
    let labels = ["今日重点", "今日日程", "快速记录", "今日复盘"];
    for i in 1..positions.len() {
        match (positions[i - 1], positions[i]) {
            (Some(prev), Some(curr)) if curr < prev => {
                return Err(format!(
                    "文件 {path} 标题顺序异常：「{a}」出现在「{b}」之后",
                    a = labels[i],
                    b = labels[i - 1]
                ));
            }
            _ => {}
        }
    }
    Ok(())
}

/// Extract the date from the `# YYYY-MM-DD` top-level heading, if present.
fn extract_date_heading(source: &str) -> Option<String> {
    source.lines().find_map(|line| {
        let trimmed = line.trim_start_matches('#').trim();
        chrono::NaiveDate::parse_from_str(trimmed, "%Y-%m-%d")
            .ok()
            .map(|d| d.format("%Y-%m-%d").to_string())
    })
}

fn section<'a>(source: &'a str, start: &str, end: &str) -> Result<&'a str, String> {
    let start_index = source
        .find(start)
        .ok_or_else(|| format!("missing section {start}"))?
        + start.len();
    let end_index = source[start_index..]
        .find(end)
        .map(|index| start_index + index)
        .ok_or_else(|| format!("missing section {end}"))?;
    Ok(&source[start_index..end_index])
}

fn section_to_end<'a>(source: &'a str, start: &str) -> Result<&'a str, String> {
    let start_index = source
        .find(start)
        .ok_or_else(|| format!("missing section {start}"))?
        + start.len();
    Ok(&source[start_index..])
}

/// Body of the review section, stopping at the free-zone boundary. The boundary
/// is either the legacy `<!-- lifescale:unmanaged:start -->` marker or the clean
/// `---` horizontal rule; whichever appears first. The returned slice EXCLUDES
/// the boundary token (review content only). If neither is present, the review
/// body runs to end of file.
fn section_to_freezone_or_end<'a>(source: &'a str, start: &str) -> Result<&'a str, String> {
    let body = section_to_end(source, start)?;
    let marker = body.find(UNMANAGED_START);
    let rule = find_horizontal_rule(body);
    let boundary = match (marker, rule) {
        (Some(m), Some(r)) => Some(m.min(r)),
        (Some(m), None) => Some(m),
        (None, Some(r)) => Some(r),
        (None, None) => None,
    };
    Ok(boundary.map(|index| &body[..index]).unwrap_or(body))
}

/// Extract the user's free-zone tail. Legacy files wrap it in
/// `<!-- lifescale:unmanaged:start -->` / `<!-- lifescale:unmanaged:end -->`;
/// clean files put it after a `---` rule following the review section. Returns
/// an empty string when no free zone is present (R104-4, R104-9).
fn unmanaged_section(source: &str) -> Result<String, String> {
    // Legacy format: HTML-comment wrapped region.
    if let Some(start) = source.find(UNMANAGED_START) {
        let content_start = start + UNMANAGED_START.len();
        let end = source[content_start..]
            .find(UNMANAGED_END)
            .map(|index| content_start + index)
            .ok_or_else(|| "missing unmanaged section end marker".to_owned())?;
        return Ok(source[content_start..end].trim().to_owned());
    }
    // Clean format: everything after the first `---` rule that follows the
    // review heading. The `---` may also serve as a frontmatter fence, so the
    // search starts from the review section onward.
    let review_idx = source
        .find(SECTION_REVIEW)
        .ok_or("missing review section")?;
    let after_review = &source[review_idx..];
    Ok(find_horizontal_rule(after_review)
        .map(|index| {
            after_review[index + FREE_ZONE_DIVIDER.len()..]
                .trim()
                .to_owned()
        })
        .unwrap_or_default())
}

/// Find the byte index of a standalone `---` horizontal-rule line (the line
/// contains only `---` after trimming). Returns `None` if absent. A `---` that
/// is part of frontmatter is indistinguishable by content alone, so callers
/// must scope the search past any frontmatter (e.g. start from the review
/// section).
fn find_horizontal_rule(source: &str) -> Option<usize> {
    source
        .find("\n---\n")
        .map(|index| index + 1)
        .or_else(|| source.find("\n---\r\n").map(|index| index + 1))
        .or_else(|| {
            // A trailing `---` with no following newline (end of file).
            source
                .find("\n---")
                .filter(|&index| {
                    source[index + 4..].is_empty() || source[index + 4..].starts_with('\n')
                })
                .map(|index| index + 1)
        })
}

fn frontmatter_value(source: &str, key: &str) -> Option<String> {
    if !source.starts_with("---\n") {
        return None;
    }
    source[4..]
        .lines()
        .take_while(|line| *line != "---")
        .find_map(|line| {
            let (candidate, value) = line.split_once(':')?;
            (candidate.trim() == key).then(|| value.trim().to_owned())
        })
}

fn marker_id(line: &str, kind: &str) -> Option<String> {
    let prefix = format!("<!-- lifescale:{kind}:");
    line.trim()
        .strip_prefix(&prefix)?
        .strip_suffix(" -->")
        .map(ToOwned::to_owned)
}

fn parse_checkbox_text(line: &str) -> Option<String> {
    let trimmed = line.trim();
    let rest = trimmed
        .strip_prefix("- [ ] ")
        .or_else(|| trimmed.strip_prefix("- [x] "))
        .or_else(|| trimmed.strip_prefix("- [X] "))?;
    Some(rest.trim().to_owned())
}

fn parse_schedules(
    path: &str,
    body: &str,
    focus_ids: &[String],
    focus_texts: &[String],
) -> Vec<ScheduleItem> {
    let mut result = Vec::new();
    let mut pending_id: Option<String> = None;
    let mut occurrences = HashMap::<String, usize>::new();
    for line in body.lines() {
        // Legacy files precede each schedule with an anchor comment carrying the
        // stable id. Clean files have no anchor, so identity is derived from the
        // path, semantic type, normalized content and duplicate ordinal. A cache
        // rebuild therefore produces exactly the same child ids.
        if let Some(id) = marker_id(line, "schedule") {
            pending_id = Some(id);
            continue;
        }
        let trimmed = line.trim();

        // Try task format first: `- [ ] [工作] content` or `- [x] [工作] content`.
        if let Some((completed, rest)) = parse_checkline(trimmed) {
            let Some(category_end) = rest.strip_prefix('[').and_then(|value| value.find(']'))
            else {
                continue;
            };
            let label = rest[1..category_end + 1].trim_end_matches(']');
            let category = label_to_category(label);
            let content_and_time = rest[category_end + 2..].trim();
            let (content, time) = parse_content_time(content_and_time);
            let identity = format!("{category}|{content}|{}|{completed}", time);
            let occurrence = next_occurrence(&mut occurrences, &identity);
            let id = pending_id
                .take()
                .unwrap_or_else(|| derived_id(path, "schedule:task", &identity, occurrence));
            result.push(ScheduleItem {
                is_focus: focus_ids.iter().any(|value| value == &id)
                    || (focus_ids.is_empty() && focus_texts.iter().any(|value| value == &content)),
                id,
                content,
                time,
                category,
                kind: "task".to_owned(),
                completed,
            });
            continue;
        }

        // Try record format: `- [生活] content @ time` (no check prefix).
        // The bracket here is the category tag, not a checkbox.
        if let Some(rest) = trimmed.strip_prefix("- [") {
            if let Some(close) = rest.find(']') {
                let bracket_content = &rest[..close];
                // A task checkbox is " ", "x" or "X"; a record's bracket is a
                // category label like 工作/学习/生活 or work/study/life. Only
                // treat as record if the bracket content is NOT a checkbox.
                if bracket_content.trim() != "x"
                    && bracket_content.trim() != "X"
                    && bracket_content.trim() != " "
                {
                    let category = label_to_category(bracket_content.trim());
                    let content_and_time = rest[close + 1..].trim();
                    let (content, time) = parse_content_time(content_and_time);
                    let identity = format!("{category}|{content}|{}", time);
                    let occurrence = next_occurrence(&mut occurrences, &identity);
                    let id = pending_id.take().unwrap_or_else(|| {
                        derived_id(path, "schedule:record", &identity, occurrence)
                    });
                    result.push(ScheduleItem {
                        is_focus: false,
                        id,
                        content,
                        time,
                        category,
                        kind: "record".to_owned(),
                        completed: false,
                    });
                    continue;
                }
            }
        }
    }
    result
}

fn parse_checkline(line: &str) -> Option<(bool, &str)> {
    if let Some(rest) = line.strip_prefix("- [ ] ") {
        Some((false, rest))
    } else if let Some(rest) = line
        .strip_prefix("- [x] ")
        .or_else(|| line.strip_prefix("- [X] "))
    {
        Some((true, rest))
    } else {
        None
    }
}

fn parse_content_time(value: &str) -> (String, Value) {
    let Some((content, raw_time)) = value.rsplit_once(" @ ") else {
        return (
            value.to_owned(),
            serde_json::json!({ "mode": "unscheduled" }),
        );
    };
    if let Some((start, end)) = raw_time.split_once(" - ") {
        (
            content.to_owned(),
            serde_json::json!({
                "mode": "range",
                "start": start,
                "end": end,
                "endsAtDayBoundary": end == "00:00"
            }),
        )
    } else {
        (
            content.to_owned(),
            serde_json::json!({ "mode": "point", "at": raw_time }),
        )
    }
}

fn parse_notes(path: &str, body: &str) -> Vec<crate::QuickNote> {
    let mut result = Vec::new();
    let mut pending_id: Option<String> = None;
    let mut occurrences = HashMap::<String, usize>::new();
    for line in body.lines() {
        // Legacy files precede each note with an anchor comment.
        if let Some(id) = marker_id(line, "quick-note") {
            pending_id = Some(id);
            continue;
        }
        let Some(raw) = line.trim().strip_prefix("- ") else {
            continue;
        };
        // Legacy files append a `(timestamp)` suffix; clean files omit it. Both
        // are tolerated — a missing suffix yields an empty `created_at`.
        let (content, created_at) = raw
            .rsplit_once(" (")
            .and_then(|(content, time)| {
                Some((content.to_owned(), time.strip_suffix(')')?.to_owned()))
            })
            .unwrap_or_else(|| (raw.to_owned(), String::new()));
        let normalized = content.split_whitespace().collect::<Vec<_>>().join(" ");
        let occurrence = next_occurrence(&mut occurrences, &normalized);
        result.push(crate::QuickNote {
            id: pending_id
                .take()
                .unwrap_or_else(|| derived_id(path, "quick-note", &normalized, occurrence)),
            content,
            created_at,
        });
    }
    result
}

fn next_occurrence(occurrences: &mut HashMap<String, usize>, value: &str) -> usize {
    let occurrence = occurrences.entry(value.to_owned()).or_insert(0);
    let current = *occurrence;
    *occurrence += 1;
    current
}

fn derived_id(path: &str, kind: &str, content: &str, occurrence: usize) -> String {
    let normalized = content.split_whitespace().collect::<Vec<_>>().join(" ");
    let mut hash = 0xcbf29ce484222325_u64;
    for byte in format!("{path}\u{1f}{kind}\u{1f}{normalized}\u{1f}{occurrence}").bytes() {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("derived-{kind}-{hash:016x}").replace(':', "-")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_record() -> DailyRecord {
        DailyRecord {
            id: "record-1".into(),
            vault_id: "vault".into(),
            date: "2026-07-29".into(),
            schedules: vec![ScheduleItem {
                id: "schedule-1".into(),
                content: "写设计".into(),
                time: serde_json::json!({"mode":"range","start":"09:00","end":"10:00","endsAtDayBoundary":false}),
                category: "work".into(),
                kind: "task".into(),
                completed: false,
                is_focus: true,
            }],
            quick_notes: vec![crate::QuickNote {
                id: "note-1".into(),
                content: "一条快记".into(),
                created_at: "2026-07-29T10:00:00+08:00".into(),
            }],
            review: ReviewProgress {
                content: "完成".into(),
                completed: true,
            },
            status: RecordStatus::Formalized,
            formalized_at: None,
            last_saved_at: None,
            revision: 3,
            artifact_path: "daily/2026/07/2026-07-29.md".into(),
            projection_status: ProjectionStatus::Clean,
            projected_revision: Some(3),
            projection_error: None,
            unmanaged_markdown: "## 我的附注\n\n不会被投影覆盖。".into(),
        }
    }

    #[test]
    fn clean_render_has_no_embedded_metadata() {
        // R104-1: zero YAML frontmatter, zero HTML comments, zero timestamps.
        let source = render(&sample_record());
        assert!(
            !source.starts_with("---\n"),
            "must not start with frontmatter"
        );
        assert!(
            !source.contains("lifescale:"),
            "must not contain any lifescale marker: {source}"
        );
        assert!(
            !source.contains("<!--"),
            "must not contain HTML comments: {source}"
        );
        assert!(
            !source.contains("2026-07-29T10:00:00"),
            "must not contain the note timestamp: {source}"
        );
    }

    #[test]
    fn clean_render_uses_chinese_category_labels() {
        // R104-2: work/study/life → 工作/学习/生活 in the file.
        let source = render(&sample_record());
        assert!(
            source.contains("- [ ] [工作] 写设计"),
            "focus/task line: {source}"
        );
    }

    #[test]
    fn clean_render_free_zone_uses_horizontal_rule() {
        // R104-4: free zone separated by `---`, not comment markers.
        let source = render(&sample_record());
        assert!(
            source.contains("\n---\n## 我的附注"),
            "free zone after rule: {source}"
        );
        assert!(
            !source.contains("unmanaged:start") && !source.contains("unmanaged:end"),
            "must not emit unmanaged markers: {source}"
        );
    }

    #[test]
    fn clean_roundtrip_preserves_business_content() {
        // Render→parse on the clean format. Entity ids may change (the file
        // carries none); business content must survive intact, and the caller
        // supplies the record id via fallback (R104-6).
        let record = sample_record();
        let source = render(&record);
        let parsed = parse(
            "vault",
            &record.date,
            &record.artifact_path,
            &source,
            Some("record-1"),
        )
        .unwrap();
        assert_eq!(parsed.id, "record-1");
        assert_eq!(parsed.date, record.date);
        assert_eq!(parsed.schedules.len(), 1);
        assert_eq!(parsed.schedules[0].content, "写设计");
        assert_eq!(parsed.schedules[0].category, "work");
        assert_eq!(parsed.schedules[0].kind, "task");
        assert!(!parsed.schedules[0].completed);
        assert!(parsed.schedules[0].is_focus);
        assert_eq!(parsed.quick_notes.len(), 1);
        assert_eq!(parsed.quick_notes[0].content, "一条快记");
        assert_eq!(parsed.review.content, "完成");
        assert_eq!(parsed.unmanaged_markdown, record.unmanaged_markdown);
    }

    #[test]
    fn legacy_format_parses_and_recovers_id_from_frontmatter() {
        // R104-5: a v0.1.0–v0.1.3 file (frontmatter + anchors + timestamp) must
        // still parse, extracting id/revision from the frontmatter.
        let legacy = "\
---
lifescale_schema: 3
lifescale_record_id: legacy-record-9
lifescale_revision: 7
---

## 今日重点
- [ ] 写设计

## 今日日程
<!-- lifescale:schedule:legacy-sched-1 -->
- [ ] [work] 写设计 @ 09:00 - 10:00

## 快速记录
<!-- lifescale:quick-note:legacy-note-1 -->
- 一条快记 (2026-07-29T10:00:00+08:00)

## 今日复盘
完成

<!-- lifescale:unmanaged:start -->
## 我的附注

不会被投影覆盖。
<!-- lifescale:unmanaged:end -->
";
        let parsed = parse(
            "vault",
            "2026-07-29",
            "daily/2026/07/2026-07-29.md",
            legacy,
            None,
        )
        .expect("legacy file must parse");
        assert_eq!(parsed.id, "legacy-record-9");
        assert_eq!(parsed.revision, 7);
        assert_eq!(parsed.schedules.len(), 1);
        assert_eq!(parsed.schedules[0].id, "legacy-sched-1");
        assert_eq!(parsed.schedules[0].category, "work");
        assert_eq!(parsed.quick_notes.len(), 1);
        assert_eq!(parsed.quick_notes[0].id, "legacy-note-1");
        assert_eq!(
            parsed.quick_notes[0].created_at,
            "2026-07-29T10:00:00+08:00"
        );
        assert_eq!(parsed.review.content, "完成");
        assert_eq!(parsed.unmanaged_markdown, "## 我的附注\n\n不会被投影覆盖。");
    }

    #[test]
    fn legacy_format_cleans_to_pure_on_reproject() {
        // R104-10: parse a legacy file, re-render → output must be clean.
        let legacy = "\
---
lifescale_schema: 3
lifescale_record_id: legacy-record-9
lifescale_revision: 7
---

## 今日重点
- [ ] 写设计

## 今日日程
<!-- lifescale:schedule:legacy-sched-1 -->
- [ ] [work] 写设计 @ 09:00 - 10:00

## 快速记录
<!-- lifescale:quick-note:legacy-note-1 -->
- 一条快记 (2026-07-29T10:00:00+08:00)

## 今日复盘
完成
<!-- lifescale:unmanaged:start -->
保留的自由文本。
<!-- lifescale:unmanaged:end -->
";
        let parsed = parse(
            "vault",
            "2026-07-29",
            "daily/2026/07/2026-07-29.md",
            legacy,
            None,
        )
        .unwrap();
        let reprojected = render(&parsed);
        assert!(!reprojected.starts_with("---\n"));
        assert!(!reprojected.contains("lifescale:"));
        assert!(!reprojected.contains("<!--"));
        assert!(!reprojected.contains("2026-07-29T10:00:00"));
        assert!(reprojected.contains("- [ ] [工作] 写设计"));
        assert!(reprojected.contains("- 一条快记"));
        assert!(reprojected.contains("\n---\n保留的自由文本。"));
    }

    #[test]
    fn bilingual_category_parse() {
        // R104-8: both Chinese labels and legacy English values map to the same
        // stored category.
        let body = "\
- [ ] [工作] 任务一
- [x] [学习] 任务二
- [生活] 记录一
- [work] task-a
- [study] task-b
- [life] record-b
";
        let schedules = parse_schedules("daily/test.md", body, &[], &[]);
        assert_eq!(schedules.len(), 6);
        assert_eq!(schedules[0].category, "work");
        assert_eq!(schedules[1].category, "study");
        assert_eq!(schedules[2].category, "life");
        assert_eq!(schedules[3].category, "work");
        assert_eq!(schedules[4].category, "study");
        assert_eq!(schedules[5].category, "life");
    }

    #[test]
    fn record_kind_renders_without_check_prefix() {
        // R-103 + R104-2: record items use plain list with a Chinese label.
        let item = ScheduleItem {
            id: "s1".into(),
            content: "记得取快递".into(),
            time: serde_json::json!({"mode":"unscheduled"}),
            category: "life".into(),
            kind: "record".into(),
            completed: false,
            is_focus: false,
        };
        let rendered = render_schedule(&item);
        assert_eq!(rendered, "- [生活] 记得取快递");
    }

    #[test]
    fn task_kind_renders_with_check_prefix() {
        let item = ScheduleItem {
            id: "s1".into(),
            content: "写周报".into(),
            time: serde_json::json!({"mode":"unscheduled"}),
            category: "work".into(),
            kind: "task".into(),
            completed: false,
            is_focus: false,
        };
        let rendered = render_schedule(&item);
        assert_eq!(rendered, "- [ ] [工作] 写周报");
    }

    #[test]
    fn parse_distinguishes_task_and_record() {
        // R103-8: lines with `- [ ]`/`- [x]` prefix → task; plain `- [cat]` → record.
        let body = "\
- [ ] [work] 产品评审 @ 14:00 - 15:00
- [x] [study] 完成阅读
- [life] 记得喝水
- [work] 确认设计
";
        let schedules = parse_schedules("daily/test.md", body, &[], &[]);
        assert_eq!(schedules.len(), 4);
        assert_eq!(schedules[0].kind, "task");
        assert!(!schedules[0].completed);
        assert_eq!(schedules[1].kind, "task");
        assert!(schedules[1].completed);
        assert_eq!(schedules[2].kind, "record");
        assert_eq!(schedules[2].category, "life");
        assert_eq!(schedules[3].kind, "record");
        assert_eq!(schedules[3].category, "work");
    }

    #[test]
    fn task_record_roundtrip() {
        let record = DailyRecord {
            id: "record-2".into(),
            vault_id: "vault".into(),
            date: "2026-08-02".into(),
            schedules: vec![
                ScheduleItem {
                    id: "task-1".into(),
                    content: "完成任务".into(),
                    time: serde_json::json!({"mode":"point","at":"10:00"}),
                    category: "work".into(),
                    kind: "task".into(),
                    completed: true,
                    is_focus: false,
                },
                ScheduleItem {
                    id: "record-1".into(),
                    content: "仅备忘".into(),
                    time: serde_json::json!({"mode":"unscheduled"}),
                    category: "life".into(),
                    kind: "record".into(),
                    completed: false,
                    is_focus: false,
                },
            ],
            quick_notes: vec![],
            review: ReviewProgress {
                content: "".into(),
                completed: true,
            },
            status: crate::RecordStatus::Formalized,
            formalized_at: None,
            last_saved_at: None,
            revision: 1,
            artifact_path: "daily/2026/08/2026-08-02.md".into(),
            projection_status: crate::ProjectionStatus::Clean,
            projected_revision: None,
            projection_error: None,
            unmanaged_markdown: "".into(),
        };
        let source = render(&record);
        // Task with Chinese label + `[x]`; record with Chinese label, no `[ ]`.
        assert!(source.contains("- [x] [工作] 完成任务"));
        assert!(source.contains("- [生活] 仅备忘"));
        assert!(!source.contains("- [ ] [生活] 仅备忘"));
        // Parse back and verify kinds survive roundtrip.
        let parsed = parse(
            "vault",
            &record.date,
            &record.artifact_path,
            &source,
            Some("record-2"),
        )
        .unwrap();
        assert_eq!(parsed.schedules.len(), 2);
        let task = parsed.schedules.iter().find(|s| s.kind == "task").unwrap();
        assert!(task.completed);
        assert_eq!(task.category, "work");
        let rec = parsed
            .schedules
            .iter()
            .find(|s| s.kind == "record")
            .unwrap();
        assert_eq!(rec.category, "life");
    }

    #[test]
    fn free_zone_roundtrip_with_horizontal_rule() {
        // R104-4 / R104-9: free zone delimited by `---` survives render→parse.
        let mut record = sample_record();
        record.unmanaged_markdown = "这里是我自己写的补充笔记。\n\n第二段。".into();
        let source = render(&record);
        assert!(source.contains("\n---\n这里是我自己写的补充笔记。"));
        let parsed = parse(
            "vault",
            &record.date,
            &record.artifact_path,
            &source,
            Some("record-1"),
        )
        .unwrap();
        assert_eq!(parsed.unmanaged_markdown, record.unmanaged_markdown);
    }

    #[test]
    fn no_free_zone_omits_divider() {
        // When there is no tail content, the `---` rule is not emitted.
        let mut record = sample_record();
        record.unmanaged_markdown = "".into();
        let source = render(&record);
        assert!(
            !source.contains("\n---\n"),
            "no divider when free zone is empty: {source}"
        );
    }

    #[test]
    fn parse_rejects_invalid_date_format() {
        // R106-2 file-level: date must be YYYY-MM-DD.
        let result = parse("vault", "not-a-date", "x.md", "# 不重要\n", None);
        assert!(result.is_err());
        assert!(
            result.unwrap_err().contains("日期"),
            "should reject invalid date"
        );
    }

    #[test]
    fn parse_rejects_missing_heading() {
        // R106-2 title-level: a required heading is absent.
        let source = "# 2026-08-03\n\n## 今日重点\n- [ ] 任务\n\n## 今日日程\n- [ ] [工作] 任务\n\n## 快速记录\n- 记录\n";
        let result = parse("vault", "2026-08-03", "daily/x.md", source, None);
        assert!(result.is_err());
        assert!(
            result.as_ref().unwrap_err().contains("缺少必需标题"),
            "should report missing heading: {:?}",
            result.err()
        );
    }

    #[test]
    fn parse_rejects_wrong_heading_order() {
        // R106-2 order-level: 今日日程 appears before 今日重点.
        let source = "# 2026-08-03\n\n## 今日日程\n- [ ] [工作] 任务\n\n## 今日重点\n- [ ] 重点\n\n## 快速记录\n- 记录\n\n## 今日复盘\n复盘内容\n";
        let result = parse("vault", "2026-08-03", "daily/x.md", source, None);
        assert!(result.is_err());
        assert!(
            result.as_ref().unwrap_err().contains("顺序异常"),
            "should report order error: {:?}",
            result.err()
        );
    }

    #[test]
    fn parse_rejects_date_heading_mismatch() {
        // R106-2 consistency-level: # heading date ≠ file date.
        let source = "# 2026-08-01\n\n## 今日重点\n- [ ] 任务\n\n## 今日日程\n- [ ] [工作] 任务\n\n## 快速记录\n- 记录\n\n## 今日复盘\n复盘\n";
        let result = parse("vault", "2026-08-03", "daily/2026-08-03.md", source, None);
        assert!(result.is_err());
        assert!(
            result.as_ref().unwrap_err().contains("不一致"),
            "should report date mismatch: {:?}",
            result.err()
        );
    }

    #[test]
    fn parse_error_includes_file_path() {
        // R106-3: error message must contain the file path for user guidance.
        let result = parse(
            "vault",
            "2026-08-03",
            "我的记录/每日卡片/2026/08/2026-08-03.md",
            "# 损坏\n",
            None,
        );
        assert!(result.is_err());
        assert!(
            result
                .unwrap_err()
                .contains("我的记录/每日卡片/2026/08/2026-08-03.md"),
            "error must include file path"
        );
    }

    #[test]
    fn clean_file_rebuild_uses_deterministic_child_ids() {
        let source = "# 2026-08-03\n\n## 今日重点\n\n## 今日日程\n- [ ] [工作] 重复任务\n- [ ] [工作] 重复任务\n\n## 快速记录\n- 同一条\n- 同一条\n\n## 今日复盘\n完成\n";
        let first = parse(
            "vault",
            "2026-08-03",
            "我的记录/每日卡片/2026/08/2026-08-03.md",
            source,
            None,
        )
        .unwrap();
        let second = parse(
            "vault",
            "2026-08-03",
            "我的记录/每日卡片/2026/08/2026-08-03.md",
            source,
            None,
        )
        .unwrap();
        assert_eq!(first.id, second.id);
        assert_eq!(
            first
                .schedules
                .iter()
                .map(|item| &item.id)
                .collect::<Vec<_>>(),
            second
                .schedules
                .iter()
                .map(|item| &item.id)
                .collect::<Vec<_>>()
        );
        assert_ne!(first.schedules[0].id, first.schedules[1].id);
        assert_eq!(
            first
                .quick_notes
                .iter()
                .map(|item| &item.id)
                .collect::<Vec<_>>(),
            second
                .quick_notes
                .iter()
                .map(|item| &item.id)
                .collect::<Vec<_>>()
        );
        assert_ne!(first.quick_notes[0].id, first.quick_notes[1].id);
    }
}
