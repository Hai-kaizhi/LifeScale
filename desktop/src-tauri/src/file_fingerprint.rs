use serde::{Deserialize, Serialize};
use std::{fs, path::Path, time::SystemTime};

#[derive(Clone, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FileFingerprint {
    pub mtime_millis: u64,
    pub content_hash: String,
}

pub fn content_hash(content: &[u8]) -> String {
    let mut hash = 0xcbf29ce484222325_u64;
    for byte in content {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}

pub fn fingerprint_for_bytes(path: &Path, content: &[u8]) -> std::io::Result<FileFingerprint> {
    let modified = fs::metadata(path)?.modified()?;
    let mtime_millis = modified
        .duration_since(SystemTime::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64;
    Ok(FileFingerprint {
        mtime_millis,
        content_hash: content_hash(content),
    })
}

pub fn fingerprint_for_path(path: &Path) -> std::io::Result<FileFingerprint> {
    let content = fs::read(path)?;
    fingerprint_for_bytes(path, &content)
}
