import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/app/app_shell.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/features/calendar/unified_calendar_page.dart';
import 'package:lifescale_mobile/features/plan/presentation/plan_controller.dart';

import '../test_env.dart';

/// testWidgets 运行在 fake-async 区，真实文件 IO（FileKernelService）必须经
/// tester.runAsync 才能完成；每次动作后先让 IO 跑完，再泵帧刷新 UI。
///
/// 注意：这里用 pump（而非 pumpAndSettle）——统一日历在回顾加载中会出现
/// 不确定动画的 CircularProgressIndicator，pumpAndSettle 会一直等待动画结束
/// 而超时；pumpUntil 轮询循环已经覆盖「IO 完成 → 状态回写 → 重建」。
Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 150)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// 轮询直到 finder 命中（覆盖「动作 → 真实 IO → 状态回写 → 重建」全链路）。
Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await settle(tester);
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('pumpUntil 超时：未找到目标组件');
}

String keyOf(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

void main() {
  TestEnv? env;
  setUp(() async {
    env = await TestEnv.setUp();
  });
  tearDown(() async {
    await env?.tearDown();
  });

  Future<ProviderContainer> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: UnifiedCalendarPage()),
      ),
    );
    await settle(tester);
    return ProviderScope.containerOf(
      tester.element(find.byType(UnifiedCalendarPage)),
    );
  }

  Future<void> selectKind(
    WidgetTester tester,
    ProviderContainer container,
    PlanKind kind,
  ) async {
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<PlanKind>),
        matching: find.text(switch (kind) {
          PlanKind.day => '日',
          PlanKind.week => '周',
          PlanKind.month => '月',
          PlanKind.year => '年',
        }),
      ),
    );
    await settle(tester);
  }

  testWidgets('v0.6 统一日历：当前周进入周计划清单（空态）', (tester) async {
    await pumpPage(tester);
    // 标题「日历」+ 顶部对称切换按钮的「日历」段都会命中。
    expect(find.text('日历'), findsWidgets);
    await pumpUntil(tester, find.text('还没有这份计划'));
  });

  testWidgets('v0.6 统一日历：今天「日」只读并跳今日页编辑', (tester) async {
    final container = await pumpPage(tester);
    await selectKind(tester, container, PlanKind.day);
    await pumpUntil(tester, find.text('去今日页编辑'));
    expect(find.text('当天没有日程记录'), findsOneWidget);
  });

  testWidgets('v0.6 统一日历：未来日进入日计划（可添加日程）', (tester) async {
    final container = await pumpPage(tester);
    await selectKind(tester, container, PlanKind.day);
    final future = DateTime.now().add(const Duration(days: 10));
    container
        .read(planControllerProvider.notifier)
        .selectCalendarDate(future);
    await pumpUntil(tester, find.text('这一天还没有日程'));
    expect(find.text('添加日程'), findsOneWidget);
  });

  testWidgets('v0.6 统一日历：过去日进入日回看并可编辑这一天', (tester) async {
    final container = await pumpPage(tester);
    await selectKind(tester, container, PlanKind.day);
    final past = DateTime.now().subtract(const Duration(days: 30));
    container
        .read(planControllerProvider.notifier)
        .selectCalendarDate(past);
    await pumpUntil(tester, find.text('日回看'));
    expect(find.text('编辑这一天'), findsOneWidget);
  });

  testWidgets('v0.6 统一日历：未来周进入周计划清单', (tester) async {
    final container = await pumpPage(tester);
    final future = DateTime.now().add(const Duration(days: 20));
    container
        .read(planControllerProvider.notifier)
        .selectCalendarDate(future);
    await pumpUntil(tester, find.text('还没有这份计划'));
  });

  testWidgets('v0.6 统一日历：过去周进入周回顾（含周报入口）', (tester) async {
    final container = await pumpPage(tester);
    final past = DateTime.now().subtract(const Duration(days: 30));
    container
        .read(planControllerProvider.notifier)
        .selectCalendarDate(past);
    await pumpUntil(tester, find.text('本周概览'));
    // 周报按钮在回顾列表底部，滚动到可见后再断言（ListView 懒构建）。
    await tester.dragUntilVisible(
      find.text('生成周报'),
      find.byType(ListView).last,
      const Offset(0, -160),
    );
    expect(find.text('生成周报'), findsOneWidget);
  });

  testWidgets('v0.6 统一日历：过去月进入月回顾（含月报入口）', (tester) async {
    final container = await pumpPage(tester);
    await selectKind(tester, container, PlanKind.month);
    final now = DateTime.now();
    final pastMonth = DateTime(now.year, now.month - 1, 15);
    container
        .read(planControllerProvider.notifier)
        .selectCalendarDate(pastMonth);
    await pumpUntil(tester, find.text('本月概览'));
    expect(find.text('生成月报'), findsOneWidget);
  });

  testWidgets('v0.6 统一日历：未来年进入年计划清单，过去年展示年度回顾占位',
      (tester) async {
    final container = await pumpPage(tester);
    await selectKind(tester, container, PlanKind.year);
    await pumpUntil(tester, find.text('还没有这份计划'));

    final pastYear = DateTime(DateTime.now().year - 1, 6, 15);
    container
        .read(planControllerProvider.notifier)
        .selectCalendarDate(pastYear);
    await pumpUntil(tester, find.text('年度回顾将在后续版本提供'));
  });

  testWidgets('v0.6 统一日历：四档粒度切换与「今日 | 日历」对称切换', (tester) async {
    final container = await pumpPage(tester);
    for (final (label, kind) in [
      ('周', PlanKind.week),
      ('月', PlanKind.month),
      ('年', PlanKind.year),
      ('日', PlanKind.day),
    ]) {
      await selectKind(tester, container, kind);
      expect(find.text(label), findsWidgets);
    }
    expect(find.text('今天'), findsOneWidget);
    // 与今日页同款的「今日 | 日历」切换：日历侧选中，点「今日」发出回今日信号。
    expect(find.text('回今日页'), findsNothing);
    final todaySegment = find.descendant(
      of: find.byType(SegmentedButton<bool>),
      matching: find.text('今日'),
    );
    expect(todaySegment, findsOneWidget);
    await tester.tap(todaySegment);
    await settle(tester);
    final nav = container.read(appShellNavProvider);
    expect(nav.tab, AppTab.today);
    expect(nav.todayDate, isNotNull);
  });
}
