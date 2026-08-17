import 'dart:convert';

/// 文件指纹：跨端并发校验与内容身份。
///
/// 本文件 1:1 对齐桌面端 `lifescale-core/.../file_fingerprint.rs` 与
/// `markdown.rs::derived_id` 的 FNV-1a 64-bit 哈希。
///
/// 对应需求：R-INF-203（文件指纹与原子写入）、R-108（跨端契约）。
///
/// ⚠️ 哈希口径：桌面端实际实现为 FNV-1a 64-bit（非技术文档 §4.2 写的 sha256）。
/// 以桌面端实现为准（AC-D6-1-1 跨端一致硬条件），本文件复刻 FNV-1a。
class FileFingerprint {
  FileFingerprint({required this.mtimeMillis, required this.contentHash});

  /// 文件最后修改时间（毫秒，Unix epoch）。仅用于快速判定，不是内容身份。
  final int mtimeMillis;

  /// 内容哈希（FNV-1a 64-bit，16 位小写十六进制）。
  ///
  /// 用于内容身份、并发校验、导出核对。mtime 相同但内容不同时以本字段识别为不同版本。
  final String contentHash;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FileFingerprint &&
          runtimeType == other.runtimeType &&
          mtimeMillis == other.mtimeMillis &&
          contentHash == other.contentHash;

  @override
  int get hashCode => Object.hash(mtimeMillis, contentHash);

  @override
  String toString() =>
      'FileFingerprint(mtimeMillis: $mtimeMillis, contentHash: $contentHash)';
}

/// FNV-1a 64-bit offset basis 与 prime（与 Rust `0xcbf29ce484222325` / `0x100000001b3` 一致）。
final BigInt _fnvOffsetBasis = BigInt.parse('cbf29ce484222325', radix: 16);
final BigInt _fnvPrime = BigInt.parse('100000001b3', radix: 16);
final BigInt _mask64 = (BigInt.one << 64) - BigInt.one;

/// 计算字节数组的 FNV-1a 64-bit 哈希，返回 16 位小写十六进制字符串。
///
/// 与 Rust 端 `content_hash(content: &[u8])` 逐字节一致：
/// ```rust
/// let mut hash = 0xcbf29ce484222325_u64;
/// for byte in content {
///     hash ^= u64::from(*byte);
///     hash = hash.wrapping_mul(0x100000001b3);
/// }
/// format!("{hash:016x}")
/// ```
String fnv1a64Hex(List<int> bytes) {
  final sink = Fnv1a64Sink()..add(bytes);
  return sink.hex;
}

/// 可增量计算的 FNV-1a 64-bit，用于大文件流式快照。
class Fnv1a64Sink {
  BigInt _hash = _fnvOffsetBasis;

  void add(List<int> bytes) {
    for (final b in bytes) {
      _hash = _hash ^ BigInt.from(b & 0xff);
      _hash = (_hash * _fnvPrime) & _mask64;
    }
  }

  String get hex => _hash.toRadixString(16).padLeft(16, '0');
}

/// 计算字符串（UTF-8 编码）的 FNV-1a 64-bit 哈希。
String fnv1a64OfString(String content) {
  return fnv1a64Hex(utf8.encode(content));
}

/// 派生子项确定性 ID。
///
/// 与 Rust 端 `markdown.rs::derived_id(path, kind, content, occurrence)` 一致：
/// 对 `"{path}\u{1f}{kind}\u{1f}{normalized}\u{1f}{occurrence}"` 做 FNV-1a 64-bit，
/// 返回 `derived-{kind}-{hash:016x}`（冒号替换为 `-` 以兼容文件名）。
///
/// `normalized` = 内容按空白切分后用单空格重新连接。
String derivedId({
  required String path,
  required String kind,
  required String content,
  int occurrence = 0,
}) {
  final normalized = content.split(WhitespacePattern.pattern).join(' ');
  final source = '$path\u{1f}$kind\u{1f}$normalized\u{1f}$occurrence';
  final hash = fnv1a64Hex(utf8.encode(source));
  final hashNoColon = hash.replaceAll(':', '-');
  return 'derived-$kind-$hashNoColon';
}

/// 内部使用的空白切分正则（匹配任意 Unicode 空白，连续空白合并）。
class WhitespacePattern {
  static final RegExp pattern = RegExp(r'\s+');
}
