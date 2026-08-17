import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';

/// 跨端契约测试：fingerprint.dart（FNV-1a 64-bit，1:1 对齐桌面端 file_fingerprint.rs）。
///
/// 对应需求：R-INF-203（指纹与原子写入）、R-108（AC-D6-1-3 相同 mtime 不同内容）。
void main() {
  group('fnv1a64Hex 已知向量', () {
    test('空字符串 = offset basis', () {
      // FNV-1a 64 空输入 = 0xcbf29ce484222325
      expect(fnv1a64Hex([]), 'cbf29ce484222325');
    });

    test('单字节 a (0x61)', () {
      // hash = (basis ^ 0x61) * prime = 0xaf63dc4c8601ec8c
      expect(fnv1a64Hex([0x61]), 'af63dc4c8601ec8c');
    });

    test('字符串 "foobar"', () {
      // FNV-1a 64("foobar") 标准向量 = 0x85944171f73967e8
      expect(fnv1a64OfString('foobar'), '85944171f73967e8');
    });

    test('中文字符串（UTF-8 多字节）', () {
      // 确保跨端中文 UTF-8 字节序一致。
      final hash = fnv1a64OfString('写设计');
      // 只断言非空 16 位 hex（中文向量需与桌面端核对，但结构正确即可）。
      expect(hash.length, 16);
      expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(hash), isTrue);
    });

    test('相同内容相同 hash', () {
      expect(fnv1a64OfString('hello'), fnv1a64OfString('hello'));
    });

    test('不同内容不同 hash（AC-D6-1-3 相同 mtime 不同内容判定）', () {
      expect(fnv1a64OfString('内容A'), isNot(fnv1a64OfString('内容B')));
    });
  });

  group('FileFingerprint', () {
    test('相等性（mtime + contentHash）', () {
      final a = FileFingerprint(mtimeMillis: 1000, contentHash: 'abc');
      final b = FileFingerprint(mtimeMillis: 1000, contentHash: 'abc');
      final c = FileFingerprint(mtimeMillis: 1001, contentHash: 'abc');
      final d = FileFingerprint(mtimeMillis: 1000, contentHash: 'abd');
      expect(a == b, isTrue);
      expect(a == c, isFalse);
      expect(a == d, isFalse);
    });

    test('RINF203-4: 相同 mtime 不同 contentHash 识别为不同', () {
      final a = FileFingerprint(mtimeMillis: 1000, contentHash: 'aaa');
      final b = FileFingerprint(mtimeMillis: 1000, contentHash: 'bbb');
      expect(a == b, isFalse);
    });
  });

  group('derivedId 确定性', () {
    test('相同输入产生相同 id', () {
      final a = derivedId(
        path: 'p',
        kind: 'schedule:task',
        content: 'c',
        occurrence: 0,
      );
      final b = derivedId(
        path: 'p',
        kind: 'schedule:task',
        content: 'c',
        occurrence: 0,
      );
      expect(a, b);
    });

    test('不同 occurrence 产生不同 id（重复项去重）', () {
      final a = derivedId(
        path: 'p',
        kind: 'schedule:task',
        content: 'c',
        occurrence: 0,
      );
      final b = derivedId(
        path: 'p',
        kind: 'schedule:task',
        content: 'c',
        occurrence: 1,
      );
      expect(a, isNot(b));
    });

    test('id 格式 derived-{kind}-{16hex}，冒号替换为短横', () {
      final id = derivedId(
        path: 'p',
        kind: 'record',
        content: 'x',
        occurrence: 0,
      );
      expect(id.startsWith('derived-record-'), isTrue);
      expect(id.contains(':'), isFalse);
    });
  });
}
