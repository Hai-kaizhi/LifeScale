/// 跨端仓库目录布局常量（单一可信源）。
///
/// 本文件 1:1 对齐桌面端 `lifescale-core/src/paths.rs`。
/// 中文分组结构（v0.1.5 起）：LifeScale 自动生成的文档统一收纳进「我的记录」
/// 父目录。知识库无固定目录——用户可在 vault 根下任意位置自建文件夹/文件。
///
/// 卡片身份基于文件名 `YYYY-MM-DD.md`，目录改名不破坏身份推导。
/// 所有路径字符串的唯一来源，避免散落在多文件的并行常量。
///
/// 对应需求：R-108（跨端契约 Android 侧落地）。
library;

/// 父目录：LifeScale 自动生成的文档（每日卡片/周报/月报）。
const String kGeneratedRoot = '我的记录';

/// 每日卡片目录（原 `daily/`）。内部保留 `YYYY/MM/YYYY-MM-DD.md` 子结构。
const String kDailyDir = '我的记录/每日卡片';

/// 周报目录（原 `review/week/`）。
const String kWeeklyReportDir = '我的记录/周报';

/// 月报目录（原 `review/month/`）。
const String kMonthlyReportDir = '我的记录/月报';

/// 由日期生成每日卡片的 vault 相对路径。
///
/// 例：`dailyCardPath('2026-08-03')` → `我的记录/每日卡片/2026/08/2026-08-03.md`。
/// `date` 必须是 `YYYY-MM-DD` 格式；调用方负责保证。
String dailyCardPath(String date) {
  // date 形如 "2026-08-03"，按字符切片取年/月，与 Rust 端 `&date[0..4]`/`&date[5..7]` 一致。
  return '$kDailyDir/${date.substring(0, 4)}/${date.substring(5, 7)}/$date.md';
}

/// 路径是否属于 LifeScale 生成区。
///
/// 用于知识库只读保护——生成区文件在左侧栏可见，但不能被知识库写操作修改。
/// 只读范围**仅限三个固定子目录**：每日卡片、周报、月报。父目录 `我的记录`
/// 本身及其他用户自建内容不受保护。
bool isGeneratedPath(String relative) {
  return _isUnderFixedDir(relative, kDailyDir) ||
      _isUnderFixedDir(relative, kWeeklyReportDir) ||
      _isUnderFixedDir(relative, kMonthlyReportDir);
}

/// `path` 是否等于 `dir` 或位于 `dir/` 下。
bool _isUnderFixedDir(String path, String dir) {
  if (path == dir) {
    return true;
  }
  return path.startsWith('$dir/');
}
