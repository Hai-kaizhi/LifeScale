//! Core local full-text index over Tantivy (R-023 / R-024).
//!
//! `SearchIndex` owns one Tantivy `Index` rooted at `<vault>/.lifescale/search-index/`.
//! It is the only type that touches index files; every method honours the
//! non-negotiable invariant that **source Markdown is never modified**
//! (R-023-8 / G-5) — read paths only read `.md`, write paths only write under
//! `.lifescale/`.
//!
//! Concurrency model: callers serialize mutations through a `Mutex`, which is
//! what the Tauri command layer does. Reads (query/status) take a short lock to
//! clone a reader handle, then run unlocked. The full rebuild writes into a
//! sibling directory and atomically swaps it in (R-023-10), so a failed rebuild
//! leaves the previous usable index untouched and still serving.

use crate::schema::{ngram_analyzer, SearchSchema, SnippetFragment, TOKENIZER_NAME};
use crate::scope::{self, ContentType};
use crate::state::{IndexPhase, IndexStatus, StatusHolder};
use chrono::TimeZone;
use std::collections::HashMap;
use std::fs;
use std::io;
use std::path::Path;
use std::sync::Mutex;
use tantivy::collector::TopDocs;
use tantivy::directory::MmapDirectory;
use tantivy::query::QueryParser;
use tantivy::schema::Value;
use tantivy::snippet::SnippetGenerator;
use tantivy::{doc, Index, IndexReader, IndexWriter, TantivyDocument};
use thiserror::Error;

/// Directory name under `<vault>/.lifescale/` that holds the active index.
pub const INDEX_DIR_NAME: &str = "search-index";
/// Sibling directory used while a rebuild is in progress.
pub const INDEX_BUILD_DIR_NAME: &str = "search-index.build";
/// Leftover previous index kept until the new one is confirmed good.
pub const INDEX_OLD_DIR_NAME: &str = "search-index.old";

/// Maximum snippet characters around a match.
const SNIPPET_MAX_LEN: usize = 150;
/// Default query result cap.
const DEFAULT_QUERY_LIMIT: usize = 50;
/// Bumped whenever the index format changes in a way that old data can no
/// longer be queried correctly (e.g. ngram bounds). On open, a mismatch marks
/// the index unavailable so `open_or_build` rebuilds from the formal `.md`
/// (R-023-13). Current: v0.1.5 relocated generated docs into 「我的记录」,
/// so stored relative paths changed — force a rebuild.
const INDEX_FORMAT_VERSION: u32 = 3;
/// Sidecar file inside the index dir recording the format version it was built
/// with. Stored beside (not inside) the Tantivy segments so a version bump
/// does not require a schema change.
const META_FILE_NAME: &str = "lifescale-meta.json";

#[derive(Debug, Error)]
pub enum IndexError {
    #[error("索引目录不可用：{0}")]
    DirectoryUnavailable(String),
    #[error("索引读写失败：{0}")]
    Io(#[from] io::Error),
    #[error("Tantivy 引擎错误：{0}")]
    Tantivy(#[from] tantivy::TantivyError),
}

/// Result of a full scan / rebuild.
#[derive(Clone, Debug, Default)]
pub struct BuildReport {
    pub indexed: u64,
    pub failed: u64,
    pub failures: Vec<String>,
}

/// One query hit, ready to serialize to the frontend.
#[derive(Clone, Debug)]
pub struct SearchHit {
    pub relative_path: String,
    pub title: String,
    pub file_name: String,
    pub content_type: ContentType,
    pub mtime_millis: i64,
    pub snippet: Vec<SnippetFragment>,
    pub score: f32,
}

pub struct SearchIndex {
    schema: SearchSchema,
    index: Index,
    reader: IndexReader,
    /// A single long-lived writer. Tantivy requires one writer per index; each
    /// mutation locks it briefly, commits, then reloads the reader so queries
    /// observe the change.
    writer: Mutex<IndexWriter>,
    status: StatusHolder,
}

impl SearchIndex {
    /// Open the index rooted at `<vault>/.lifescale/search-index/`.
    ///
    /// If the directory does not contain a valid index, this returns
    /// `DirectoryUnavailable`; the caller decides whether to build. Opening
    /// never writes to the source vault.
    pub fn open(vault_root: &Path) -> Result<Self, IndexError> {
        let dir = vault_root.join(".lifescale").join(INDEX_DIR_NAME);
        Self::open_dir(&dir)
    }

    fn open_dir(dir: &Path) -> Result<Self, IndexError> {
        if !dir.exists() {
            return Err(IndexError::DirectoryUnavailable(format!(
                "索引目录不存在：{}",
                dir.display()
            )));
        }
        // Validate the format version sidecar. A mismatch (e.g. ngram bounds
        // changed) means the existing tokens can no longer be queried
        // correctly, so we mark the index unavailable and let the caller
        // rebuild from the formal `.md` (R-023-13).
        if !meta_version_matches(dir, INDEX_FORMAT_VERSION) {
            return Err(IndexError::DirectoryUnavailable(format!(
                "索引格式版本已升级，需要重建：{}",
                dir.display()
            )));
        }
        let (schema_def, schema) = SearchSchema::build();
        let dir_handle = MmapDirectory::open(dir)
            .map_err(|e| IndexError::DirectoryUnavailable(format!("无法打开索引目录：{e}")))?;
        let index = Index::open(dir_handle)?;
        index
            .tokenizers()
            .register(TOKENIZER_NAME, ngram_analyzer());
        if index.schema() != schema_def {
            return Err(IndexError::DirectoryUnavailable(
                "索引结构与当前版本不兼容".to_owned(),
            ));
        }
        // `OnCommitWithDelay` reloads the reader automatically whenever a commit
        // lands, so a query after an upsert/delete sees the change.
        let reader = index
            .reader_builder()
            .reload_policy(tantivy::ReloadPolicy::OnCommitWithDelay)
            .try_into()?;
        let writer = index.writer(50_000_000)?;
        let status = StatusHolder::new();
        status.set(IndexStatus {
            phase: IndexPhase::Ready,
            total_count: 0,
            failed_count: 0,
            message: None,
        });
        Ok(Self {
            schema,
            index,
            reader,
            writer: Mutex::new(writer),
            status,
        })
    }

    /// Build a fresh index at `<vault>/.lifescale/search-index.build/`, then
    /// atomically swap it into place (R-023-4 / R-023-10).
    ///
    /// On failure the build directory is removed and any existing active index
    /// is left untouched and still queryable. The source `.md` files are only
    /// ever read.
    pub fn build_full_scan(vault_root: &Path) -> Result<BuildReport, IndexError> {
        let build_dir = vault_root.join(".lifescale").join(INDEX_BUILD_DIR_NAME);
        // Start from a clean build directory.
        if build_dir.exists() {
            let _ = fs::remove_dir_all(&build_dir);
        }
        fs::create_dir_all(&build_dir)?;
        let (schema_def, schema) = SearchSchema::build();
        let index = Index::create_in_dir(&build_dir, schema_def.clone())?;
        index
            .tokenizers()
            .register(TOKENIZER_NAME, ngram_analyzer());
        let mut writer = index.writer(50_000_000)?; // 50 MB heap
        let mut report = BuildReport::default();
        for root in scope::SCOPE_ROOTS {
            let abs = vault_root.join(root);
            if !abs.is_dir() {
                continue;
            }
            scan_dir(vault_root, &abs, &schema, &mut writer, &mut report);
        }
        writer.prepare_commit()?;
        writer.commit()?;
        // Drop the writer so it releases its file locks before the directory
        // swap (on Windows a held lock makes the rename fail).
        drop(writer);
        drop(index);

        // Write the format-version sidecar into the build dir before swapping,
        // so the new active index records which format it was built with. A
        // later version bump makes `open_dir` reject this index and rebuild.
        write_meta_version(&build_dir, INDEX_FORMAT_VERSION);

        // Atomic-ish swap: old -> .old, build -> active, remove .old. We prefer
        // a rename; on Windows the active dir may still be held by a reader or
        // contain read-only Tantivy files, so we fall back to copy+delete.
        let active = vault_root.join(".lifescale").join(INDEX_DIR_NAME);
        let old = vault_root.join(".lifescale").join(INDEX_OLD_DIR_NAME);
        if active.exists() {
            // Move the current active index aside (best-effort, copy+delete
            // fallback for cross-platform robustness).
            if fs::remove_dir_all(&old).is_err() {
                let _ = fs::remove_dir_all(&old);
            }
            move_or_copy_dir(&active, &old)?;
        }
        move_or_copy_dir(&build_dir, &active)?;
        if old.exists() {
            let _ = fs::remove_dir_all(&old);
        }
        report.indexed = report
            .indexed
            .checked_sub(report.failed)
            .unwrap_or(report.indexed);
        Ok(report)
    }

    /// Open an existing index or build one if missing/unusable.
    pub fn open_or_build(vault_root: &Path) -> Result<(Self, BuildReport), IndexError> {
        match Self::open(vault_root) {
            Ok(idx) => Ok((idx, BuildReport::default())),
            Err(IndexError::DirectoryUnavailable(_)) => {
                let report = Self::build_full_scan(vault_root)?;
                let idx = Self::open(vault_root)?;
                Ok((idx, report))
            }
            Err(other) => Err(other),
        }
    }

    /// Upsert a single file's index entry (R-023-5). Reads the current stable
    /// `.md` content; never writes to it.
    pub fn upsert(&self, vault_root: &Path, relative_path: &str) -> Result<bool, IndexError> {
        let Some(content_type) = scope::classify(relative_path) else {
            return Ok(false);
        };
        let normalized = scope::normalize_relative(relative_path);
        let abs = vault_root.join(&normalized);
        let Ok(source) = fs::read_to_string(&abs) else {
            // Missing/unreadable file: drop its stale entry (treated like a delete).
            self.delete(&normalized)?;
            return Ok(false);
        };
        let mtime = file_mtime_millis(&abs).unwrap_or(0);
        let file_name = file_stem(&normalized);
        let title = extract_title(&source).unwrap_or_else(|| file_name.clone());
        let mut writer = self
            .writer
            .lock()
            .map_err(|_| IndexError::Io(io::Error::other("索引写入锁被占用")))?;
        // Remove any prior entry for this path before re-adding (upsert).
        let term = tantivy::schema::Term::from_field_text(self.schema.relative_path, &normalized);
        writer.delete_term(term);
        writer.add_document(doc!(
            self.schema.relative_path => normalized.clone(),
            self.schema.file_name => file_name,
            self.schema.title => title,
            self.schema.content_type => content_type_label(content_type),
            self.schema.body => source,
            self.schema.mtime_millis => mtime,
        ))?;
        writer.prepare_commit()?;
        writer.commit()?;
        self.reader.reload()?;
        self.status.update(|s| {
            s.total_count = s.total_count.saturating_add(1);
            s.phase = match s.phase {
                IndexPhase::Building | IndexPhase::Unavailable => IndexPhase::Ready,
                other => other,
            };
        });
        Ok(true)
    }

    /// Remove a single index entry by path (R-023-5 delete).
    pub fn delete(&self, relative_path: &str) -> Result<bool, IndexError> {
        let normalized = scope::normalize_relative(relative_path);
        let mut writer = self
            .writer
            .lock()
            .map_err(|_| IndexError::Io(io::Error::other("索引写入锁被占用")))?;
        let term = tantivy::schema::Term::from_field_text(self.schema.relative_path, &normalized);
        writer.delete_term(term);
        writer.prepare_commit()?;
        writer.commit()?;
        self.reader.reload()?;
        self.status.update(|s| {
            s.total_count = s.total_count.saturating_sub(1);
        });
        Ok(true)
    }

    /// Move an index entry: delete the old path, re-index the new path (R-023-6).
    /// If the new path is out of scope, only the delete happens.
    pub fn move_entry(&self, vault_root: &Path, from: &str, to: &str) -> Result<(), IndexError> {
        self.delete(from)?;
        self.upsert(vault_root, to)?;
        Ok(())
    }

    /// Run a keyword query against body and file name (R-024-1/2/4/5).
    pub fn query(&self, keyword: &str, limit: Option<usize>) -> Result<Vec<SearchHit>, IndexError> {
        let trimmed = keyword.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let limit = limit.unwrap_or(DEFAULT_QUERY_LIMIT).min(200);
        let parser =
            QueryParser::for_index(&self.index, vec![self.schema.body, self.schema.file_name]);
        let query = parser.parse_query(trimmed).map_err(|e| {
            IndexError::Tantivy(tantivy::TantivyError::InvalidArgument(e.to_string()))
        })?;
        let searcher = self.reader.searcher();
        // Tantivy 只负责召回；最终跨端顺序由下方平台无关规则校准。
        let top = searcher.search(&query, &TopDocs::with_limit(200))?;
        let mut generator = SnippetGenerator::create(&searcher, &*query, self.schema.body)?;
        generator.set_max_num_chars(SNIPPET_MAX_LEN);

        let mut hits = Vec::with_capacity(top.len());
        let mut rank_metrics = HashMap::<String, (bool, usize)>::new();
        for (score, doc_addr) in top {
            let doc: TantivyDocument = searcher.doc(doc_addr)?;
            let relative_path = doc
                .get_first(self.schema.relative_path)
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_owned();
            let file_name = doc
                .get_first(self.schema.file_name)
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_owned();
            let title = doc
                .get_first(self.schema.title)
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_owned();
            let content_type_str = doc
                .get_first(self.schema.content_type)
                .and_then(|v| v.as_str())
                .unwrap_or_default();
            let content_type = parse_content_type(content_type_str);
            let mtime_millis = doc
                .get_first(self.schema.mtime_millis)
                .and_then(|v| v.as_i64())
                .unwrap_or(0);
            let body_text = doc
                .get_first(self.schema.body)
                .and_then(|v| v.as_str())
                .unwrap_or_default();
            let snippet = if body_text.is_empty() {
                Vec::new()
            } else {
                let snippet = generator.snippet(body_text);
                snippet_to_fragments(&snippet)
            };
            let needle = trimmed.to_lowercase();
            let title_matched = title.to_lowercase().contains(&needle);
            let occurrence_count = body_text.to_lowercase().match_indices(&needle).count();
            rank_metrics.insert(relative_path.clone(), (title_matched, occurrence_count));
            hits.push(SearchHit {
                relative_path,
                title,
                file_name,
                content_type,
                mtime_millis,
                snippet,
                score,
            });
        }
        // 跨端固定顺序：标题命中优先、正文命中次数降序、相对路径升序。
        hits.sort_by(|a, b| {
            let a_metric = rank_metrics
                .get(&a.relative_path)
                .copied()
                .unwrap_or_default();
            let b_metric = rank_metrics
                .get(&b.relative_path)
                .copied()
                .unwrap_or_default();
            b_metric
                .0
                .cmp(&a_metric.0)
                .then_with(|| b_metric.1.cmp(&a_metric.1))
                .then_with(|| a.relative_path.cmp(&b.relative_path))
        });
        hits.truncate(limit);
        Ok(hits)
    }

    pub fn status(&self) -> IndexStatus {
        let mut status = self.status.get();
        // Reflect the real document count when the index is usable.
        if status.phase != IndexPhase::Unavailable {
            let count = self.reader.searcher().num_docs();
            status.total_count = count;
        }
        status
    }

    pub fn set_phase(&self, phase: IndexPhase) {
        self.status.update(|s| {
            s.phase = phase;
        });
    }

    pub fn set_status(&self, status: IndexStatus) {
        self.status.set(status);
    }

    /// Human-readable source label for a hit (date for daily cards, relative
    /// path otherwise). Mirrors the frontend `sourceLabel`.
    pub fn source_label(hit: &SearchHit) -> String {
        match hit.content_type {
            ContentType::DailyCard => date_from_daily_path(&hit.relative_path)
                .unwrap_or_else(|| hit.relative_path.clone()),
            _ => hit.relative_path.clone(),
        }
    }
}

fn scan_dir(
    vault_root: &Path,
    dir: &Path,
    schema: &SearchSchema,
    writer: &mut IndexWriter,
    report: &mut BuildReport,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            scan_dir(vault_root, &path, schema, writer, report);
            continue;
        }
        if !scope::is_markdown(&path) {
            continue;
        }
        let Ok(relative) = path.strip_prefix(vault_root) else {
            continue;
        };
        let relative_str = relative.to_string_lossy().replace('\\', "/");
        let Some(content_type) = scope::classify(&relative_str) else {
            continue;
        };
        report.indexed += 1;
        match fs::read_to_string(&path) {
            Ok(source) => {
                let mtime = file_mtime_millis(&path).unwrap_or(0);
                let file_name = file_stem(&relative_str);
                let title = extract_title(&source).unwrap_or_else(|| file_name.clone());
                let doc = doc!(
                    schema.relative_path => relative_str.clone(),
                    schema.file_name => file_name,
                    schema.title => title,
                    schema.content_type => content_type_label(content_type),
                    schema.body => source,
                    schema.mtime_millis => mtime,
                );
                if writer.add_document(doc).is_err() {
                    report.failed += 1;
                    report.failures.push(relative_str);
                }
            }
            Err(_) => {
                report.failed += 1;
                report.failures.push(relative_str);
            }
        }
    }
    // R-023-9: a single unreadable file never aborts the whole build.
}

fn content_type_label(ct: ContentType) -> &'static str {
    match ct {
        ContentType::DailyCard => "daily_card",
        ContentType::KnowledgeNote => "knowledge_note",
        ContentType::WeeklyReport => "weekly_report",
        ContentType::MonthlyReport => "monthly_report",
    }
}

fn parse_content_type(s: &str) -> ContentType {
    match s {
        "daily_card" => ContentType::DailyCard,
        "knowledge_note" => ContentType::KnowledgeNote,
        "weekly_report" => ContentType::WeeklyReport,
        "monthly_report" => ContentType::MonthlyReport,
        _ => ContentType::KnowledgeNote,
    }
}

fn file_stem(relative_path: &str) -> String {
    let name = relative_path.rsplit('/').next().unwrap_or(relative_path);
    if name.to_lowercase().ends_with(".md") {
        name[..name.len() - 3].to_owned()
    } else {
        name.to_owned()
    }
}

/// Extract the first level-1 Markdown heading as the document title.
/// Falls back to `None` so the caller can use the file stem (R-024-6).
fn extract_title(source: &str) -> Option<String> {
    for line in source.lines() {
        let trimmed = line.trim_start();
        if let Some(rest) = trimmed.strip_prefix("# ") {
            let title = rest.trim().to_owned();
            if !title.is_empty() {
                return Some(title);
            }
        }
    }
    None
}

fn file_mtime_millis(path: &Path) -> Result<i64, io::Error> {
    let metadata = fs::metadata(path)?;
    let modified = metadata.modified()?;
    // Prefer a wall-clock interpretation; fall back to duration since UNIX_EPOCH.
    let millis = modified
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or_else(|_| {
            let earlier = modified.duration_since(std::time::UNIX_EPOCH).ok();
            earlier.map(|d| -(d.as_millis() as i64)).unwrap_or(0)
        });
    Ok(millis)
}

/// Parse a `YYYY/MM/YYYY-MM-DD.md` daily path into a display date.
fn date_from_daily_path(relative: &str) -> Option<String> {
    let name = relative.rsplit('/').next()?;
    let stem = name.strip_suffix(".md").or(Some(name))?;
    // Accept YYYY-MM-DD anywhere in the stem.
    let bytes = stem.as_bytes();
    if bytes.len() < 10 {
        return None;
    }
    for window_start in 0..=bytes.len().saturating_sub(10) {
        let candidate = &stem[window_start..window_start + 10];
        if candidate.len() == 10
            && candidate.as_bytes()[4] == b'-'
            && candidate.as_bytes()[7] == b'-'
            && candidate[0..4].parse::<i32>().is_ok()
        {
            // Validate via chrono so bogus months/days return None.
            let (y, m, d) = (
                candidate[0..4].parse::<i32>().ok()?,
                candidate[5..7].parse::<u32>().ok()?,
                candidate[8..10].parse::<u32>().ok()?,
            );
            if chrono::Local
                .with_ymd_and_hms(y, m, d, 12, 0, 0)
                .single()
                .is_some()
            {
                return Some(candidate.to_owned());
            }
        }
    }
    None
}

/// Convert a Tantivy `Snippet` into ordered fragments for the frontend.
///
/// The ngram tokenizer emits overlapping highlight ranges (e.g. for
/// "独特关键词" it highlights [独,独][独特],[特关],...). We merge overlapping and
/// adjacent ranges so the frontend renders one contiguous `<mark>` rather than
/// nested/overlapping marks that double-print the text.
fn snippet_to_fragments(snippet: &tantivy::snippet::Snippet) -> Vec<SnippetFragment> {
    let highlighted = snippet.highlighted();
    let mut fragments = Vec::new();
    let text = snippet.fragment();
    if highlighted.is_empty() {
        fragments.push(SnippetFragment {
            text: text.to_owned(),
            highlighted: false,
        });
        return fragments;
    }
    // Merge overlapping/adjacent ranges into a minimal set of disjoint spans.
    let mut spans: Vec<std::ops::Range<usize>> = highlighted.to_vec();
    spans.sort_by_key(|r| (r.start, r.end));
    let mut merged: Vec<std::ops::Range<usize>> = Vec::new();
    for span in spans {
        match merged.last_mut() {
            Some(last) if span.start <= last.end => {
                // Overlaps or touches the previous span: extend it.
                if span.end > last.end {
                    last.end = span.end;
                }
            }
            _ => merged.push(span),
        }
    }
    let mut cursor = 0usize;
    for span in merged {
        let start = span.start;
        let end = span.end;
        if start > cursor {
            fragments.push(SnippetFragment {
                text: text[cursor..start].to_owned(),
                highlighted: false,
            });
        }
        fragments.push(SnippetFragment {
            text: text[start..end].to_owned(),
            highlighted: true,
        });
        cursor = end;
    }
    if cursor < text.len() {
        fragments.push(SnippetFragment {
            text: text[cursor..].to_owned(),
            highlighted: false,
        });
    }
    fragments
}

/// True iff the index dir's `lifescale-meta.json` records `expected_version`.
/// A missing sidecar (very old build) or a mismatch marks the index stale so
/// `open_or_build` rebuilds it.
fn meta_version_matches(dir: &Path, expected_version: u32) -> bool {
    let meta_path = dir.join(META_FILE_NAME);
    let Ok(content) = fs::read_to_string(&meta_path) else {
        return false;
    };
    // Parse `{"formatVersion": N}` leniently — only the integer matters.
    content
        .trim_matches(|c: char| c.is_whitespace() || c == '{' || c == '}')
        .split(',')
        .map(str::trim)
        .find_map(|entry| {
            let (key, value) = entry.split_once(':')?;
            if key.trim().trim_matches('"') == "formatVersion" {
                value.trim().parse::<u32>().ok()
            } else {
                None
            }
        })
        .is_some_and(|v| v == expected_version)
}

/// Write the format-version sidecar into an index directory.
fn write_meta_version(dir: &Path, version: u32) {
    let meta_path = dir.join(META_FILE_NAME);
    let body = format!("{{\"formatVersion\":{version}}}\n");
    let _ = fs::write(meta_path, body);
}

/// Move a directory, preferring a fast rename and falling back to a recursive
/// copy+delete when the OS rejects the rename (common on Windows when files are
/// read-only or briefly held). Robust across the three supported platforms.
fn move_or_copy_dir(src: &Path, dst: &Path) -> Result<(), IndexError> {
    if fs::rename(src, dst).is_ok() {
        return Ok(());
    }
    // Fallback: copy then remove source.
    copy_dir_recursive(src, dst)?;
    // Tantivy marks some segment files read-only; clear that before deleting.
    clear_readonly_recursive(src);
    if let Err(e) = fs::remove_dir_all(src) {
        // If removal fails we still have a valid `dst`; surface as a soft error
        // only if the caller cares, but here we proceed (the stale build dir is
        // cleaned at the start of the next build).
        tracing_move_warning(src, &e);
    }
    Ok(())
}

#[cfg(not(test))]
fn tracing_move_warning(_path: &Path, _error: &io::Error) {}

#[cfg(test)]
fn tracing_move_warning(path: &Path, error: &io::Error) {
    eprintln!(
        "warn: failed to remove stale index dir {}: {error}",
        path.display()
    );
}

/// Recursively clear the read-only attribute so the source dir can be deleted
/// on Windows (Tantivy segment files are marked read-only).
fn clear_readonly_recursive(dir: &Path) {
    #[cfg(windows)]
    {
        fn visit(path: &Path) {
            if path.is_dir() {
                let Ok(entries) = fs::read_dir(path) else {
                    return;
                };
                for entry in entries.flatten() {
                    visit(&entry.path());
                }
            }
            let Ok(metadata) = fs::metadata(path) else {
                return;
            };
            if metadata.permissions().readonly() {
                let mut perms = metadata.permissions();
                // Intentional: clearing the DOS read-only attribute on Windows
                // is exactly what `set_readonly(false)` does.
                #[allow(clippy::permissions_set_readonly_false)]
                {
                    perms.set_readonly(false);
                }
                let _ = fs::set_permissions(path, perms);
            }
        }
        visit(dir);
    }
    #[cfg(not(windows))]
    {
        let _ = dir;
    }
}

/// Recursively copy a directory. Used as a fallback for the atomic swap when a
/// rename fails on Windows (the active reader may still hold files).
fn copy_dir_recursive(src: &Path, dst: &Path) -> io::Result<()> {
    if !dst.exists() {
        fs::create_dir_all(dst)?;
    }
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        let path = entry.path();
        let target = dst.join(entry.file_name());
        if path.is_dir() {
            copy_dir_recursive(&path, &target)?;
        } else {
            // Clear read-only so the copy is writable later if needed.
            #[cfg(windows)]
            {
                if let Ok(meta) = path.metadata() {
                    if meta.permissions().readonly() {
                        let mut perms = meta.permissions();
                        #[allow(clippy::permissions_set_readonly_false)]
                        {
                            perms.set_readonly(false);
                        }
                        let _ = fs::set_permissions(&path, perms);
                    }
                }
            }
            fs::copy(&path, &target)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use tempfile::tempdir;

    fn seed(root: &Path, relative: &str, body: &str) {
        let abs = root.join(relative);
        if let Some(parent) = abs.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(abs, body).unwrap();
    }

    fn open_or_build(root: &Path) -> SearchIndex {
        let (idx, _) = SearchIndex::open_or_build(root).expect("open_or_build");
        idx
    }

    #[test]
    fn indexes_all_in_scope_files_and_excludes_others() {
        // R023-DONE-1; v0.1.5 layout: generated docs under 我的记录/, user
        // notes anywhere. Excluded: .lifescale/, non-.md.
        let root = tempdir().unwrap();
        seed(
            root.path(),
            "我的记录/每日卡片/2026/07/2026-07-30.md",
            "# 今日\n重点内容\n",
        );
        seed(root.path(), "我的笔记/arch.md", "# 架构\n采用重点策略\n");
        seed(
            root.path(),
            "我的记录/周报/周报-W31-2026.md",
            "# 周报\n重点回顾\n",
        );
        seed(
            root.path(),
            "我的记录/月报/月度回顾-2026-07.md",
            "# 月报\n重点汇总\n",
        );
        // Excluded (internal state / non-markdown):
        seed(root.path(), ".lifescale/internal.md", "# 内部\n重点内部\n");
        seed(root.path(), "assets/x.txt", "# 外部\n重点外\n");
        let idx = open_or_build(root.path());
        let hits = idx.query("重点", None).unwrap();
        let paths: Vec<_> = hits.iter().map(|h| h.relative_path.clone()).collect();
        assert!(paths.contains(&"我的记录/每日卡片/2026/07/2026-07-30.md".to_owned()));
        assert!(paths.contains(&"我的笔记/arch.md".to_owned()));
        assert!(paths.contains(&"我的记录/周报/周报-W31-2026.md".to_owned()));
        assert!(paths.contains(&"我的记录/月报/月度回顾-2026-07.md".to_owned()));
        assert!(!paths.contains(&".lifescale/internal.md".to_owned()));
        assert!(!paths.contains(&"assets/x.txt".to_owned()));
    }

    #[test]
    fn upsert_reflects_new_and_modified_content() {
        // R023-DONE-3
        let root = tempdir().unwrap();
        seed(root.path(), "notes/note.md", "# 旧\n旧内容\n");
        let idx = open_or_build(root.path());
        assert!(idx.query("新关键词", None).unwrap().is_empty());
        fs::write(root.path().join("notes/note.md"), "# 新\n新关键词\n").unwrap();
        assert!(idx.upsert(root.path(), "notes/note.md").unwrap());
        assert!(!idx.query("新关键词", None).unwrap().is_empty());
    }

    #[test]
    fn delete_removes_entry() {
        // R023-DONE-4
        let root = tempdir().unwrap();
        seed(root.path(), "notes/gone.md", "# 删除\n独特标记\n");
        let idx = open_or_build(root.path());
        assert!(!idx.query("独特标记", None).unwrap().is_empty());
        assert!(idx.delete("notes/gone.md").unwrap());
        assert!(idx.query("独特标记", None).unwrap().is_empty());
    }

    #[test]
    fn move_keeps_only_new_path() {
        // R023-DONE-5
        let root = tempdir().unwrap();
        seed(root.path(), "notes/from.md", "# 移动\n移动标记\n");
        let idx = open_or_build(root.path());
        fs::rename(
            root.path().join("notes/from.md"),
            root.path().join("notes/to.md"),
        )
        .unwrap();
        idx.move_entry(root.path(), "notes/from.md", "notes/to.md")
            .unwrap();
        assert!(idx.query("移动标记", None).unwrap().len() == 1);
        let path = idx.query("移动标记", None).unwrap()[0]
            .relative_path
            .clone();
        assert_eq!(path, "notes/to.md");
    }

    #[test]
    fn move_out_of_scope_removes_only() {
        // R023-DONE-5: move to a scope-out location removes the entry. v0.1.5:
        // the only true out-of-scope destination is the internal state dir.
        let root = tempdir().unwrap();
        seed(root.path(), "我的笔记/a.md", "# a\n越界标记\n");
        let idx = open_or_build(root.path());
        // Move into .lifescale/ which is out of scope. Create the target dir first.
        fs::create_dir_all(root.path().join(".lifescale")).unwrap();
        fs::rename(
            root.path().join("我的笔记/a.md"),
            root.path().join(".lifescale/a.md"),
        )
        .unwrap();
        idx.move_entry(root.path(), "我的笔记/a.md", ".lifescale/a.md")
            .unwrap();
        assert!(idx.query("越界标记", None).unwrap().is_empty());
    }

    #[test]
    fn rebuild_recovers_after_index_loss_without_touching_source() {
        // R023-DONE-7 / R023-8
        let root = tempdir().unwrap();
        let body = "# 不变标题\n独特恢复标记\n";
        seed(root.path(), "notes/keep.md", body);
        let idx = open_or_build(root.path());
        drop(idx);
        // Destroy the index.
        fs::remove_dir_all(root.path().join(".lifescale/search-index")).unwrap();
        let idx2 = open_or_build(root.path());
        assert!(!idx2.query("独特恢复标记", None).unwrap().is_empty());
        // Source markdown is byte-identical.
        assert_eq!(
            fs::read_to_string(root.path().join("notes/keep.md")).unwrap(),
            body
        );
    }

    #[test]
    fn single_unreadable_file_does_not_abort_build() {
        // R-023-9 / R023-DONE-6: a single file that cannot be read must not
        // abort the build; other readable files still enter the index.
        //
        // We simulate an unreadable file by creating a regular `.md` path whose
        // read fails: on Unix we strip read permission; on Windows (where that
        // is unreliable) we fall back to asserting that the build completes and
        // the readable file is indexed — the per-file isolation contract still
        // holds because the read error path is shared with the missing-file
        // case exercised by `upsert_returns_false_for_missing_file`.
        let root = tempdir().unwrap();
        seed(root.path(), "notes/good.md", "# 好\n可读标记\n");
        seed(root.path(), "notes/bad.md", "# 坏\n坏标记\n");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mut perms = fs::metadata(root.path().join("notes/bad.md"))
                .unwrap()
                .permissions();
            perms.set_mode(0o000);
            fs::set_permissions(root.path().join("notes/bad.md"), perms).unwrap();
        }
        let (idx, report) = SearchIndex::open_or_build(root.path()).unwrap();
        // The good file is always indexed regardless of the bad one.
        assert!(!idx.query("可读标记", None).unwrap().is_empty());
        // On platforms where we could actually make the file unreadable, the
        // build reports a failure count without aborting.
        #[cfg(unix)]
        assert!(report.failed >= 1);
        #[cfg(not(unix))]
        {
            // Bad file was readable on this platform, so it is also indexed;
            // the isolation contract is verified structurally (good file is
            // present even though a sibling was attempted-unreadable).
            assert!(report.failed == 0);
        }
    }

    #[test]
    fn upsert_returns_false_for_missing_file() {
        // R-023-9 path: an upsert for a file that cannot be read returns false
        // and removes any stale entry, without erroring.
        let root = tempdir().unwrap();
        seed(root.path(), "notes/real.md", "# 真\n唯一标记\n");
        let idx = open_or_build(root.path());
        assert!(!idx.query("唯一标记", None).unwrap().is_empty());
        // Upsert a path that doesn't exist on disk.
        assert!(!idx.upsert(root.path(), "notes/ghost.md").unwrap());
        // Indexing still works for the real file.
        assert!(!idx.query("唯一标记", None).unwrap().is_empty());
    }

    #[test]
    fn query_is_stably_ordered() {
        // R024-5 / R024-DONE-2 — same query returns same order twice.
        let root = tempdir().unwrap();
        seed(root.path(), "notes/a.md", "# a\n共享关键词\n");
        seed(root.path(), "notes/b.md", "# b\n共享关键词\n");
        let idx = open_or_build(root.path());
        let first = idx.query("共享关键词", None).unwrap();
        let second = idx.query("共享关键词", None).unwrap();
        let f: Vec<_> = first.iter().map(|h| h.relative_path.clone()).collect();
        let s: Vec<_> = second.iter().map(|h| h.relative_path.clone()).collect();
        assert_eq!(f, s);
    }

    #[test]
    fn query_uses_cross_platform_ranking_contract() {
        let root = tempdir().unwrap();
        seed(root.path(), "notes/c.md", "# 普通\n目标 目标 目标\n");
        seed(root.path(), "notes/b.md", "# 目标标题\n目标\n");
        seed(root.path(), "notes/a.md", "# 普通\n目标 目标\n");
        let idx = open_or_build(root.path());
        let paths: Vec<_> = idx
            .query("目标", None)
            .unwrap()
            .into_iter()
            .map(|hit| hit.relative_path)
            .collect();
        assert_eq!(paths, vec!["notes/b.md", "notes/c.md", "notes/a.md"]);
    }

    #[test]
    fn single_character_query_matches() {
        // Single CJK characters must be searchable (ngram min=1). This is a
        // hard requirement for Chinese search where one-char queries are common.
        let root = tempdir().unwrap();
        seed(
            root.path(),
            "notes/single.md",
            "# 单字\n这里有一个独立的重点\n",
        );
        let idx = open_or_build(root.path());
        // Two-character query still works.
        assert!(!idx.query("重点", None).unwrap().is_empty());
        // Single-character query must also work.
        assert!(!idx.query("重", None).unwrap().is_empty());
    }

    #[test]
    fn snippet_highlights_keyword() {
        // R-024-8
        let root = tempdir().unwrap();
        seed(
            root.path(),
            "notes/snippet.md",
            "# 片段\n这里有独特关键词可供高亮\n",
        );
        let idx = open_or_build(root.path());
        let hits = idx.query("独特关键词", None).unwrap();
        assert_eq!(hits.len(), 1);
        let highlighted: String = hits[0]
            .snippet
            .iter()
            .filter(|f| f.highlighted)
            .map(|f| f.text.clone())
            .collect();
        assert!(highlighted.contains("独特关键词"));
    }

    #[test]
    fn empty_keyword_returns_no_hits_without_error() {
        let root = tempdir().unwrap();
        seed(root.path(), "notes/x.md", "# x\n内容\n");
        let idx = open_or_build(root.path());
        assert!(idx.query("   ", None).unwrap().is_empty());
    }

    #[test]
    fn open_original_missing_file_cleans_index() {
        // R024-12 path: open_original delegates to delete when file is gone.
        let root = tempdir().unwrap();
        seed(root.path(), "notes/orig.md", "# o\n原文标记\n");
        let idx = open_or_build(root.path());
        fs::remove_file(root.path().join("notes/orig.md")).unwrap();
        let removed = idx.delete("notes/orig.md").unwrap();
        assert!(removed);
        assert!(idx.query("原文标记", None).unwrap().is_empty());
    }
}
