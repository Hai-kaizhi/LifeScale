import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// SHA-256 工具（仅用于附件内容寻址缓存，非文件指纹）。
///
/// ⚠️ 文件内容指纹用 FNV-1a 64-bit（见 contract/fingerprint.dart，对齐桌面端）。
/// 本类的 SHA-256 仅用于附件 CAS（附件功能在后续小版本交付，此处保留工具）。
class CryptoUtil {
  const CryptoUtil._();

  /// 文本内容 → 小写 hex。
  static String sha256Hex(String content) =>
      sha256.convert(utf8.encode(content)).toString();

  /// 原始字节 → 小写 hex（附件按 hash 内容寻址）。
  static String sha256BytesHex(Uint8List bytes) =>
      sha256.convert(bytes).toString();
}
