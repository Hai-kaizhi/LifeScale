import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/paths.dart';

/// 跨端契约测试：paths.dart（1:1 对齐桌面端 paths.rs 测试集）。
///
/// 对应需求：R-108（跨端契约 AC-D6-1-1）。
void main() {
  group('dailyCardPath', () {
    test('保持日期子结构 YYYY/MM/YYYY-MM-DD.md', () {
      // 对齐 Rust: daily_card_path_keeps_date_substructure
      expect(dailyCardPath('2026-08-03'), '我的记录/每日卡片/2026/08/2026-08-03.md');
    });

    test('其他日期', () {
      expect(dailyCardPath('2025-12-31'), '我的记录/每日卡片/2025/12/2025-12-31.md');
    });
  });

  group('isGeneratedPath', () {
    // 对齐 Rust: is_generated_path_matches_root_and_children
    test('三个固定子目录及其内容受只读保护', () {
      expect(isGeneratedPath('我的记录/每日卡片'), isTrue);
      expect(isGeneratedPath('我的记录/每日卡片/2026/08/2026-08-03.md'), isTrue);
      expect(isGeneratedPath('我的记录/周报'), isTrue);
      expect(isGeneratedPath('我的记录/周报/x.md'), isTrue);
      expect(isGeneratedPath('我的记录/月报'), isTrue);
      expect(isGeneratedPath('我的记录/月报/2026-07.md'), isTrue);
    });

    test('父目录与用户自建内容不受保护', () {
      expect(isGeneratedPath('我的记录'), isFalse);
      expect(isGeneratedPath('我的记录/每日卡片2026'), isFalse);
      expect(isGeneratedPath('我的记录/我的项目'), isFalse);
      expect(isGeneratedPath('我的笔记'), isFalse);
      expect(isGeneratedPath('我的笔记/x.md'), isFalse);
      expect(isGeneratedPath('.lifescale'), isFalse);
      expect(isGeneratedPath(''), isFalse);
    });
  });
}
