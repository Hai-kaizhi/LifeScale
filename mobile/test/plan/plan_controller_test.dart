import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/plan.dart' show PlanKind, PlanPeriod, planPath, planReviewBody;
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';
import 'package:lifescale_mobile/features/plan/data/plan_repository.dart';
import 'package:lifescale_mobile/features/plan/plan_format.dart';
import 'package:lifescale_mobile/features/plan/presentation/plan_controller.dart';

import '../test_env.dart';

Future<void> settle(FileKernelService kernel, PlanController controller,
    String expectPath) async {
  for (var i = 0; i < 40; i += 1) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
    if (await VaultStorage.exists(expectPath) &&
        controller.state.saving == false) {
      return;
    }
  }
}

void main() {
  TestEnv? env;
  setUp(() async {
    env = await TestEnv.setUp();
  });
  tearDown(() async {
    await env?.tearDown();
  });

  test('controller：新建条目落盘并回写状态（时钟固定 2026-08-14）', () async {
    final controller = PlanController(
      PlanRepository(FileKernelService()),
      clock: () => DateTime(2026, 8, 14),
    );
    const period = PlanPeriod(kind: PlanKind.week, key: '2026-W33');
    final path = planPath(period)!;

    // 等初始加载完成
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(controller.state.period.key, '2026-W33');
    expect(controller.state.file, isNull);

    controller.addPlan(
      PlanKind.week,
      PlanItemKind.task,
      '写周报',
      DateTime(2026, 8, 14),
    );
    await settle(FileKernelService(), controller, path);

    final content = await VaultStorage.readVaultFile(path);
    expect(content, contains('# 2026-W33 本周计划'));
    expect(content, contains('- [ ] [任务] 写周报'));
    expect(controller.state.file, isNotNull);
    expect(
      planChecklistItems(controller.state.file!.document).single.text,
      '写周报',
    );
  });

  test('controller：saveReview 写入 ## 周复盘 节（R163-1）', () async {
    final controller = PlanController(
      PlanRepository(FileKernelService()),
      clock: () => DateTime(2026, 8, 14),
    );
    const period = PlanPeriod(kind: PlanKind.week, key: '2026-W33');
    final path = planPath(period)!;
    await Future<void>.delayed(const Duration(milliseconds: 300));

    controller.saveReview('本周收获不错');
    for (var i = 0; i < 40; i += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (await VaultStorage.exists(path) && !controller.state.saving) break;
    }
    final content = await VaultStorage.readVaultFile(path);
    expect(content, contains('## 周复盘'));
    expect(content, contains('本周收获不错'));
    expect(planReviewBody(content!, PlanKind.week), '本周收获不错');
  });

  test('controller：滚动为移动语义——条目离开本周并出现在下周（CHG-021）', () async {
    final controller = PlanController(
      PlanRepository(FileKernelService()),
      clock: () => DateTime(2026, 8, 14),
    );
    const period = PlanPeriod(kind: PlanKind.week, key: '2026-W33');
    const nextPeriod = PlanPeriod(kind: PlanKind.week, key: '2026-W34');
    await Future<void>.delayed(const Duration(milliseconds: 300));

    controller
      ..addPlan(PlanKind.week, PlanItemKind.task, '留下来的', DateTime(2026, 8, 14))
      ..addPlan(PlanKind.week, PlanItemKind.task, '要滚走的', DateTime(2026, 8, 14));
    for (var i = 0; i < 40; i += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (await VaultStorage.exists(planPath(period)!) &&
          !controller.state.saving &&
          (controller.state.file?.document.checkboxes.length ?? 0) == 2) {
        break;
      }
    }
    final items = planChecklistItems(controller.state.file!.document);
    expect(items, hasLength(2));
    final rolling = items.firstWhere((item) => item.text == '要滚走的').lineNumber;

    await controller.rollover([rolling]);
    for (var i = 0; i < 40; i += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (await VaultStorage.exists(planPath(nextPeriod)!) &&
          !controller.state.saving) {
        break;
      }
    }

    final thisWeek = await VaultStorage.readVaultFile(planPath(period)!);
    expect(thisWeek, contains('留下来的'));
    expect(thisWeek, isNot(contains('要滚走的')));
    final nextWeek = await VaultStorage.readVaultFile(planPath(nextPeriod)!);
    expect(nextWeek, contains('要滚走的'));
  });

  test('controller：勾选/删除走串行队列且写盘', () async {
    final controller = PlanController(
      PlanRepository(FileKernelService()),
      clock: () => DateTime(2026, 8, 12),
    );
    const period = PlanPeriod(kind: PlanKind.week, key: '2026-W33');
    final path = planPath(period)!;
    await Future<void>.delayed(const Duration(milliseconds: 300));

    controller.addPlan(
      PlanKind.week,
      PlanItemKind.task,
      '买菜',
      DateTime(2026, 8, 12),
    );
    await settle(FileKernelService(), controller, path);
    final lineNumber =
        planChecklistItems(controller.state.file!.document).single.lineNumber;

    controller.toggleCheckbox(lineNumber);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(await VaultStorage.readVaultFile(path), contains('- [x] [任务] 买菜'));

    controller.deleteItem(lineNumber);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(await VaultStorage.readVaultFile(path), isNot(contains('买菜')));
  });
}
