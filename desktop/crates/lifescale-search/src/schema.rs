//! Tantivy schema + tokenizer wiring for the local full-text index.
//!
//! Schema fields (R-023-3 — the index stores at least relative path, file
//! name, searchable body, content type and last-modified time):
//! - `relative_path` — stable slash-normalized vault-relative path; the unique
//!   document key used by upsert/delete/move.
//! - `file_name` — the leaf name without extension; searchable (R-024-2 allows
//!   matching the file name).
//! - `title` — first `# ` heading when present, else the file stem; shown in
//!   results (R-024-6 "文档名称").
//! - `content_type` — one of the four content types (R-024-7).
//! - `body` — the searchable Markdown text, tokenized with the ngram tokenizer.
//! - `mtime_millis` — file last-modified time, used for tie-break ordering
//!   (R-024-5) and snippet recency.
//!
//! Tokenizer: a 2–3 gram ngram tokenizer with lowercasing. This aligns the
//! desktop index with the mobile FTS5 trigram-based spec (03A §7.4 / module
//! design §6.3): both ends index overlapping character grams so Chinese terms
//! match without a dictionary, and English matches case-insensitively (R-024-4).

use serde::{Deserialize, Serialize};
use tantivy::schema::{
    Field, IndexRecordOption, Schema, TextFieldIndexing, TextOptions, INDEXED, STORED, STRING, TEXT,
};
use tantivy::tokenizer::{LowerCaser, NgramTokenizer, TextAnalyzer};

/// Index tokenizer name (registered on every reader/writer).
pub const TOKENIZER_NAME: &str = "lifescale_ngram";

/// Minimum ngram length. `1` keeps single CJK characters searchable — a hard
/// requirement for Chinese search where one-character queries ("重", "周") are
/// common. The index size stays acceptable because most terms are still
/// multi-gram; single-gram entries only appear for isolated characters.
pub const NGRAM_MIN: usize = 1;
/// Maximum ngram length. `3` matches the mobile FTS5 trigram spec.
pub const NGRAM_MAX: usize = 3;

/// Owned bundle of the typed field handles, cheap to clone alongside a reader.
#[derive(Clone, Copy, Debug)]
pub struct SearchSchema {
    pub relative_path: Field,
    pub file_name: Field,
    pub title: Field,
    pub content_type: Field,
    pub body: Field,
    pub mtime_millis: Field,
}

impl SearchSchema {
    /// Build the schema and register the ngram tokenizer. Each index open
    /// rebuilds this; the schema is deterministic so an existing on-disk index
    /// stays compatible.
    pub fn build() -> (Schema, SearchSchema) {
        let mut builder = Schema::builder();
        // `relative_path` is a keyword/string field: it is indexed whole (no
        // tokenization) so delete-by-exact-path matches exactly one document
        // regardless of path separators. Stored for result rendering.
        let relative_path = builder.add_text_field("relative_path", STRING | STORED);
        let title = builder.add_text_field("title", TEXT | STORED);
        let content_type = builder.add_text_field("content_type", TEXT | STORED);
        // The body and file_name are indexed with the ngram tokenizer so Chinese
        // terms match without a dictionary (R-024-4). Pinning the tokenizer on
        // the field's indexing options is what makes QueryParser use it too.
        let ngram_indexing = TextFieldIndexing::default()
            .set_tokenizer(TOKENIZER_NAME)
            .set_index_option(IndexRecordOption::WithFreqsAndPositions);
        let body_options = TextOptions::default()
            .set_indexing_options(ngram_indexing.clone())
            .set_stored();
        let name_options = TextOptions::default()
            .set_indexing_options(ngram_indexing)
            .set_stored();
        let body = builder.add_text_field("body", body_options);
        let file_name = builder.add_text_field("file_name", name_options);
        let mtime_millis = builder.add_i64_field("mtime_millis", INDEXED | STORED);
        let schema = builder.build();
        let bundle = SearchSchema {
            relative_path,
            file_name,
            title,
            content_type,
            body,
            mtime_millis,
        };
        (schema, bundle)
    }
}

/// The text analyzer used for both indexing and querying. Identical on both
/// sides so a query tokenizes the same way the body was indexed.
///
/// `NgramTokenizer::new` validates min<=max and returns a `Result`; min=2/max=3
/// is always valid, so unwrapping here is provably non-panicking.
pub fn ngram_analyzer() -> TextAnalyzer {
    let tokenizer = NgramTokenizer::new(NGRAM_MIN, NGRAM_MAX, false)
        .expect("ngram bounds 2..3 are always valid");
    TextAnalyzer::builder(tokenizer).filter(LowerCaser).build()
}

/// Serialized representation of a single highlighted snippet fragment. The
/// frontend renders `<mark>` for `highlighted` spans (R-024-8).
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SnippetFragment {
    pub text: String,
    pub highlighted: bool,
}
