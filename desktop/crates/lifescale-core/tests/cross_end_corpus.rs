use lifescale_core::{markdown, parse_plan};
use serde_json::Value;
use std::fs;
use std::path::PathBuf;

fn corpus() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../cross-end-corpus")
}

fn fnv1a64(bytes: &[u8]) -> String {
    let mut hash = 0xcbf29ce484222325_u64;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}

fn derived_id(path: &str, kind: &str, content: &str, occurrence: usize) -> String {
    let normalized = content.split_whitespace().collect::<Vec<_>>().join(" ");
    format!(
        "derived-{kind}-{}",
        fnv1a64(format!("{path}\u{1f}{kind}\u{1f}{normalized}\u{1f}{occurrence}").as_bytes())
    )
    .replace(':', "-")
}

#[test]
fn shared_corpus_matches_hash_and_deterministic_id_snapshot() {
    let snapshot: Value =
        serde_json::from_slice(&fs::read(corpus().join("contract-snapshot.json")).unwrap())
            .unwrap();
    let ids = vec![
        derived_id("notes/test.md", "list-item", "repeat", 0),
        derived_id("notes/test.md", "list-item", "repeat", 1),
    ];
    assert_eq!(serde_json::to_value(ids).unwrap(), snapshot["derivedIds"]);
    let unknown = fs::read(corpus().join("unknown/future-format.xyz")).unwrap();
    assert_eq!(fnv1a64(&unknown), snapshot["unknownFileHash"]);
}

#[test]
fn unknown_markdown_fragments_survive_desktop_roundtrip() {
    let source = fs::read_to_string(corpus().join("daily/unknown_extensions.md")).unwrap();
    let parsed = markdown::parse(
        "vault",
        "2026-08-04",
        "我的记录/每日卡片/2026/08/2026-08-04.md",
        &source,
        None,
    )
    .unwrap();
    let rendered = markdown::render(&parsed);
    assert!(rendered.contains(":::custom-extension\n未知扩展必须逐字保留。\n:::"));
    assert!(rendered.contains("print(\"## 今日重点\")"));
    assert!(rendered.contains("| GFM | 表格 |"));
}

#[test]
fn plan_projection_matches_shared_snapshot() {
    let snapshot: Value =
        serde_json::from_slice(&fs::read(corpus().join("contract-snapshot.json")).unwrap())
            .unwrap();
    let source = fs::read_to_string(corpus().join("plans/weekly-rich.md")).unwrap();
    let parsed = parse_plan("计划/周/2026-W33.md", &source).unwrap();
    let value = serde_json::to_value(parsed).unwrap();
    assert_eq!(value["period"], snapshot["planProjection"]["period"]);
    assert_eq!(value["path"], snapshot["planProjection"]["path"]);
    assert_eq!(value["headings"], snapshot["planProjection"]["headings"]);
    assert_eq!(
        value["checkboxes"],
        snapshot["planProjection"]["checkboxes"]
    );
    assert_eq!(value["links"], snapshot["planProjection"]["links"]);
}
