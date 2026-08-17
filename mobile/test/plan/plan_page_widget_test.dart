import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';
import 'package:lifescale_mobile/features/plan/plan_format.dart';
import 'package:lifescale_mobile/features/plan/presentation/period_page.dart';

import '../test_env.dart';

/// testWidgets 运行在 fake-async 区，真实文件 IO（FileKernelService）必须经
/// tester.runAsync 才能完成；每次动作后先让 IO 跑完，再泵帧刷新 UI。
Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pumpAndSettle();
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


/// testWidgets 体内直接 await 真实 IO 会挂在 fake-async 区，统一经 runAsync 执行。
Future<T?> io<T>(WidgetTester tester, Future<T> Function() action) =>
    tester.runAsync(action);

void main() {
  TestEnv? env;
  setUp(() async {
    env = await TestEnv.setUp();
  });
  tearDown(() async {
    await env?.tearDown();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    // 计划页为「上日历下清单」竖屏布局，用手机逻辑尺寸（360×800）测试。
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PeriodPage()),
      ),
    );
    await settle(tester);
  }

  Finder sheetSubmit() => find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('添加计划'),
      );

  testWidgets('空态展示与新建计划全流程（弹窗→清单→落盘）', (tester) async {
    await pumpPage(tester);

    // 当前周无计划文件 → 空态
    expect(find.text('还没有这份计划'), findsOneWidget);
    expect(find.text('添加第一条计划开始安排。'), findsOneWidget);
    // 顶部结构：标题 + 周期按钮 + 今天 + 新建计划 + 周月年分段
    expect(find.text('计划'), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('新建计划'), findsOneWidget);
    final segmented = find.byType(SegmentedButton<PlanKind>);
    expect(
      find.descendant(of: segmented, matching: find.text('日')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: segmented, matching: find.text('周')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: segmented, matching: find.text('月')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: segmented, matching: find.text('年')),
      findsOneWidget,
    );

    // 打开新建 sheet（空态按钮）
    await tester.tap(find.text('添加计划'));
    await tester.pumpAndSettle();
    expect(find.text('周规划'), findsOneWidget);
    expect(find.text('月规划'), findsOneWidget);
    expect(find.text('年规划'), findsOneWidget);
    expect(find.text('任务'), findsOneWidget);
    expect(find.text('记录'), findsOneWidget);

    // 必填校验：空内容提交报错不关窗
    await tester.tap(sheetSubmit());
    await tester.pumpAndSettle();
    expect(find.text('计划内容不能为空'), findsOneWidget);

    // 填写并提交
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.tap(sheetSubmit());
    await pumpUntil(tester, find.text('写周报'));
    await tester.pumpAndSettle();

    // 清单出现条目与统计（文件保存后由派生数据回写）
    expect(find.text('写周报'), findsOneWidget);
    expect(find.text('计划清单'), findsOneWidget);
    expect(find.text('已完成 0 / 1'), findsOneWidget);

    // 落盘核对：骨架 + [任务] 前缀条目
    final now = DateTime.now();
    final period = periodFor(PlanKind.week, now);
    final content = await io(tester, () => VaultStorage.readVaultFile(planPath(period)!));
    expect(content, contains('# ${period.key} 本周计划'));
    expect(content, contains('## 计划'));
    expect(content, contains('- [ ] [任务] 写周报'));
  });

  testWidgets('勾选切换即时写盘并更新完成统计', (tester) async {
    final handle = tester.ensureSemantics();
    final period = periodFor(PlanKind.week, DateTime.now());
    await io(tester, () => VaultStorage.writeVaultFile(
      planPath(period)!,
      '# ${period.key} 本周计划\n\n## 计划\n- [ ] [任务] 买菜\n- [x] [任务] 锻炼\n- [ ] [记录] 读书笔记\n',
    ));

    await pumpPage(tester);
    await pumpUntil(tester, find.text('买菜'));
    expect(find.text('买菜'), findsOneWidget);
    expect(find.text('锻炼'), findsOneWidget);
    expect(find.text('读书笔记'), findsOneWidget);
    // 已完成只统计任务条目（记录不计入分子分母）
    expect(find.text('已完成 1 / 2'), findsOneWidget);

    // 勾选「买菜」
    await tester.tap(find.bySemanticsLabel('标记为完成'));
    await pumpUntil(tester, find.text('已完成 2 / 2'));
    await tester.pumpAndSettle();

    // 写盘核对：标记位翻转（记录条目保持原样）
    final content = await io(tester, () => VaultStorage.readVaultFile(planPath(period)!));
    expect(content, contains('- [x] [任务] 买菜'));
    expect(content, contains('- [x] [任务] 锻炼'));
    expect(content, contains('- [ ] [记录] 读书笔记'));
    handle.dispose();
  });

  testWidgets('删除条目需确认且写盘', (tester) async {
    final period = periodFor(PlanKind.week, DateTime.now());
    await io(tester, () => VaultStorage.writeVaultFile(
      planPath(period)!,
      '# ${period.key} 本周计划\n\n## 计划\n- [ ] [任务] 临时事项\n',
    ));

    await pumpPage(tester);
    await pumpUntil(tester, find.text('临时事项'));
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('删除这条计划？'), findsOneWidget);

    // 取消不动文件
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('临时事项'), findsOneWidget);

    // 确认删除
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await pumpUntil(tester, find.text('还没有计划条目，点击右上角「新建计划」添加。'));
    await tester.pumpAndSettle();

    final content = await io(tester, () => VaultStorage.readVaultFile(planPath(period)!));
    expect(content, isNot(contains('临时事项')));
  });

  testWidgets('「日」粒度：今天只读 + 跳今日页入口（R-167，AC-D9-9-3）', (tester) async {
    await pumpPage(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<PlanKind>),
        matching: find.text('日'),
      ),
    );
    await settle(tester);
    await settle(tester);

    // 今天：只读视图 + 跳今日页入口；无添加按钮（编辑入口唯一）。
    expect(find.text('当天日程'), findsOneWidget);
    expect(find.text('去今日页编辑'), findsOneWidget);
    expect(find.text('添加日程'), findsNothing);
    // 未来日的可编辑性与落盘格式由 day_plan_controller_test 覆盖
    //（建骨架仅日程段、指纹 CAS 冲突、时间方向分流）。
  });

  testWidgets('切换月粒度加载月计划文件', (tester) async {
    await pumpPage(tester);
    expect(find.text('还没有这份计划'), findsOneWidget);

    await tester.tap(find.text('月'));
    await settle(tester);
    expect(find.text('还没有这份计划'), findsOneWidget);

    final month = periodFor(PlanKind.month, DateTime.now());
    await io(tester, () => VaultStorage.writeVaultFile(
      planPath(month)!,
      '# ${month.key} 本月计划\n\n## 计划\n- [ ] [任务] 月度目标\n',
    ));
    // 重新进入触发加载（切回周再切月）
    await tester.tap(find.text('周'));
    await settle(tester);
    await tester.tap(find.text('月'));
    await pumpUntil(tester, find.text('月度目标'));
    await settle(tester);
  });
}
