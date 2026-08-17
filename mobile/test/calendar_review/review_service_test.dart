import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/features/calendar_review/data/review_service.dart';

import '../test_env.dart';

/// 单元测试：ReviewService（R-121 月/周回看、R-122 周月报）。
///
/// 覆盖业务规则：R121-1（ISO 周）、R121-2（完成度只计任务）、R121-4（异常隔离）。
void main() {
  late TestEnv env;
  late ReviewService service;

  setUp(() async {
    env = await TestEnv.setUp();
    service = ReviewService();
  });

  tearDown(() async {
    await env.tearDown();
  });

  group('R121-1 ISO 周', () {
    test('isoWeekRange 返回 7 天，首日为周一、末日为周日', () {
      final range = isoWeekRange(2026, 32);
      expect(range.length, 7);
      expect(range.first.weekday, DateTime.monday);
      expect(range.last.weekday, DateTime.sunday);
    });

    test('跨年 ISO 周归属正确（2024-12-30 属 2025 第 1 周）', () {
      final result = isoYearWeek(DateTime(2024, 12, 30));
      expect(result.year, 2025);
      expect(result.week, 1);
    });

    test('同周内日期归到同一周', () {
      // 2026-08-03（周一）与 2026-08-05（周三）同周。
      final a = isoYearWeek(DateTime(2026, 8, 3));
      final b = isoYearWeek(DateTime(2026, 8, 5));
      expect(a.year, b.year);
      expect(a.week, b.week);
    });
  });

  group('R121 月回看数据源（全部每日 Markdown，不限沉淀）', () {
    test('loadMonth 包含文件存在的日期', () async {
      await _writeDailyCard(env, '2026-08-03', withTask: true);
      await _writeDailyCard(env, '2026-08-05', withTask: false);
      final month = await service.loadMonth(2026, 8);
      expect(month.days.keys, containsAll(['2026-08-03', '2026-08-05']));
    });

    test('未存在的日期不在 days 中', () async {
      await _writeDailyCard(env, '2026-08-03', withTask: true);
      final month = await service.loadMonth(2026, 8);
      expect(month.days.containsKey('2026-08-04'), isFalse);
    });
  });

  group('R121-2 完成度只计任务', () {
    test('含任务的日期 taskTotal>0，无任务的日期 taskTotal=0', () async {
      await _writeDailyCard(env, '2026-08-03', withTask: true);
      await _writeDailyCard(env, '2026-08-05', withTask: false);
      final month = await service.loadMonth(2026, 8);
      expect(month.days['2026-08-03']!.taskTotal, greaterThan(0));
      expect(month.days['2026-08-05']!.taskTotal, 0);
      expect(month.days['2026-08-05']!.progress, 0);
    });

    test('DayStatus.hasMarker 任务/快记/复盘任一即 true', () async {
      await _writeDailyCard(env, '2026-08-03', withTask: true);
      final month = await service.loadMonth(2026, 8);
      expect(month.days['2026-08-03']!.hasMarker, isTrue);
    });
  });

  group('R121-4 异常文件隔离', () {
    test('不可解析文件计入 corruptCount 不中断整体', () async {
      await _writeDailyCard(env, '2026-08-03', withTask: true);
      // 损坏文件（缺少四个必需标题）。
      await env.writeExternalFile(
        '我的记录/每日卡片/2026/08/2026-08-04.md',
        '# 损坏文件\n无标准段',
      );
      final month = await service.loadMonth(2026, 8);
      expect(month.corruptCount, 1);
      expect(month.days['2026-08-03']?.isCorrupt, isFalse);
    });
  });

  group('R122 周月报', () {
    test('weeklyReportPath 路径含周编号', () {
      final path = service.weeklyReportPath(2026, 32);
      expect(path, contains('周报'));
      expect(path, contains('W32-2026'));
    });

    test('monthlyReportPath 路径含年月', () {
      final path = service.monthlyReportPath(2026, 8);
      expect(path, contains('月度回顾'));
      expect(path, contains('2026-08'));
    });

    test('generateWeeklyReport 生成非空 Markdown', () async {
      await _writeDailyCard(env, '2026-08-03', withTask: true);
      final yw = isoYearWeek(DateTime(2026, 8, 3));
      final md = await service.generateWeeklyReport(yw.year, yw.week);
      expect(md, contains('周报'));
      expect(md, contains('记录天数'));
    });
  });
}

/// 写一篇每日卡片测试文件（withTask 控制是否含一个未完成任务）。
Future<void> _writeDailyCard(
  TestEnv env,
  String date, {
  required bool withTask,
}) async {
  final taskLine = withTask ? '- [ ] [工作] 写测试' : '';
  final md =
      '''# $date

## 今日重点

## 今日日程
$taskLine

## 快速记录

## 今日复盘

''';
  await env.writeExternalFile(
    '我的记录/每日卡片/${date.substring(0, 4)}/${date.substring(5, 7)}/$date.md',
    md,
  );
}
