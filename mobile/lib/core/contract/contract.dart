/// 跨端契约层（1:1 对齐桌面端 `lifescale-core`）。
///
/// 本目录所有代码必须与桌面端 Rust 实现逐字节一致（AC-D6-1-1 跨端一致硬条件）。
/// 修改任一文件前，先确认桌面端 `lifescale-desktop/crates/lifescale-core/src/` 对应文件。
library;

export 'fingerprint.dart';
export 'plan.dart';
export 'model.dart';
export 'paths.dart';
export 'markdown_codec.dart';
