//! Vault directory layout constants (single source of truth).
//!
//! v0.1.5 起改为中文分组结构：LifeScale 自动生成的文档（每日卡片、周报、
//! 月报）统一收纳进「我的记录」父目录。知识库不再有固定目录——用户可在
//! vault 根下任意位置自建文件夹/文件，左侧栏展示整个 vault（生成区只读保护）。
//!
//! 卡片身份基于文件名 `YYYY-MM-DD.md`（非目录），R-104 的 content_hash 是纯内容
//! 哈希（与路径无关），因此目录改名不破坏身份推导。本模块是所有路径字符串的
//! 唯一来源，避免散落在多个文件的并行常量。

/// 父目录：LifeScale 自动生成的文档（每日卡片/周报/月报）。
pub const GENERATED_ROOT: &str = "我的记录";

/// 每日卡片目录（原 `daily/`）。内部保留 `YYYY/MM/YYYY-MM-DD.md` 子结构——
/// 它是卡片身份推导和 `date_from_path` 的依据，不可改动。
pub const DAILY_DIR: &str = "我的记录/每日卡片";

/// 周报目录（原 `review/week/`）。
pub const WEEKLY_REPORT_DIR: &str = "我的记录/周报";

/// 月报目录（原 `review/month/`）。
pub const MONTHLY_REPORT_DIR: &str = "我的记录/月报";

/// 由日期生成每日卡片的 vault 相对路径（如 `我的记录/每日卡片/2026/08/2026-08-03.md`）。
///
/// `date` 必须是 `YYYY-MM-DD` 格式；调用方负责保证（store 层在 `empty_record`
/// 调用前已校验）。
pub fn daily_card_path(date: &str) -> String {
    // date 形如 "2026-08-03"，按字符切片取年/月，避免额外分配。
    format!("{}/{}/{}/{}.md", DAILY_DIR, &date[0..4], &date[5..7], date)
}

/// 路径是否属于 LifeScale 生成区。用于知识库只读保护——生成区文件在左侧栏
/// 可见，但不能被知识库写操作（create/rename/move/delete）修改。
///
/// 只读范围**仅限三个固定子目录**：`每日卡片/`、`周报/`、`月报/`。父目录
/// `我的记录/` 本身以及其他用户自建内容（如 `我的记录/某项目/`）不受保护——
/// 用户可在那里自由增删改。这是"固定生成目录"的真实语义：只有 LifeScale
/// 按规则写入的那三个位置需要锁定。
pub fn is_generated_path(relative: &str) -> bool {
    is_under_fixed_dir(relative, DAILY_DIR)
        || is_under_fixed_dir(relative, WEEKLY_REPORT_DIR)
        || is_under_fixed_dir(relative, MONTHLY_REPORT_DIR)
}

/// `path` 是否等于 `dir` 或位于 `dir/` 下。
fn is_under_fixed_dir(path: &str, dir: &str) -> bool {
    if path == dir {
        return true;
    }
    let prefix = format!("{dir}/");
    path.starts_with(&prefix)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn daily_card_path_keeps_date_substructure() {
        assert_eq!(
            daily_card_path("2026-08-03"),
            "我的记录/每日卡片/2026/08/2026-08-03.md"
        );
    }

    #[test]
    fn is_generated_path_matches_root_and_children() {
        // The three fixed sub-directories and their contents are read-only.
        assert!(is_generated_path("我的记录/每日卡片"));
        assert!(is_generated_path("我的记录/每日卡片/2026/08/2026-08-03.md"));
        assert!(is_generated_path("我的记录/周报"));
        assert!(is_generated_path("我的记录/周报/x.md"));
        assert!(is_generated_path("我的记录/月报"));
        assert!(is_generated_path("我的记录/月报/2026-07.md"));
        // The parent `我的记录` root and user-created siblings under it are
        // NOT protected — users may freely add/remove/rename them.
        assert!(!is_generated_path("我的记录"));
        assert!(!is_generated_path("我的记录/每日卡片2026"));
        assert!(!is_generated_path("我的记录/我的项目"));
        assert!(!is_generated_path("我的笔记"));
        assert!(!is_generated_path("我的笔记/x.md"));
        assert!(!is_generated_path(".lifescale"));
        assert!(!is_generated_path(""));
    }
}
