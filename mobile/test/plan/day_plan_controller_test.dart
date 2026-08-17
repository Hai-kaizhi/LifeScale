import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/model.dart';
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';
import 'package:lifescale_mobile/features/plan/presentation/day_plan_controller.dart';
import 'package:lifescale_mobile/features/today/data/today_repository.dart';

import '../test_env.dart';

ScheduleItem _schedule({
  required String id,
  required String content,
  String category = 'work',
  String kind = 'task',
}) {
  return ScheduleItem(
    id: id,
    content: content,
    time: {
      'mode': 'range',
      'start': '09:00',
      'end': '10:00',
      'endsAtDayBoundary': false,
    },
    category: category,
    kind: kind,
    completed: false,
    isFocus: false,
  );
}

Future<void> settle(DayPlanController controller) async {
  for (var i = 0; i < 40; i += 1) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
    if (!controller.state.loading && !controller.state.saving) return;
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

  test('未来日新增日程：建骨架文件且仅日程段有内容（AC-D9-9-1）', () async {
    final controller = DayPlanController(
      TodayRepository(FileKernelService()),
      clock: () => DateTime(2026, 8, 14),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    controller.selectDate(DateTime(2026, 8, 20));
    await settle(controller);
    expect(controller.isFuture, isTrue);
    expect(controller.state.record, isNotNull);

    await controller.addSchedule(_schedule(id: 's1', content: '未来日程A'));
    await settle(controller);

    final content =
        await VaultStorage.readVaultFile('我的记录/每日卡片/2026/08/2026-08-20.md');
    expect(content, isNotNull);
    // 标准四段骨架 + 日程段唯一被填写（R167-3/6）。
    expect(content, contains('## 今日日程'));
    expect(content, contains('## 快速记录'));
    expect(content, contains('## 今日复盘'));
    expect(content, contains('- [ ] [工作] 未来日程A @ 09:00 - 10:00'));
  });

  test('时间方向分流：今天与过去只读（AC-D9-9-3）', () async {
    final controller = DayPlanController(
      TodayRepository(FileKernelService()),
      clock: () => DateTime(2026, 8, 14),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(controller.isFuture, isFalse);

    controller.selectDate(DateTime(2026, 8, 1));
    await settle(controller);
    expect(controller.isFuture, isFalse);
  });

  test('外部修改后再保存进入冲突态，覆盖后成功（AC-D9-9-1/G-3）', () async {
    final controller = DayPlanController(
      TodayRepository(FileKernelService()),
      clock: () => DateTime(2026, 8, 14),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    controller.selectDate(DateTime(2026, 8, 21));
    await settle(controller);
    await controller.addSchedule(_schedule(id: 's1', content: '第一条'));
    await settle(controller);

    // 模拟外部直写（绕过指纹）。
    await VaultStorage.writeVaultFile(
      '我的记录/每日卡片/2026/08/2026-08-21.md',
      '# 外部版本\n',
    );
    await controller.addSchedule(_schedule(id: 's2', content: '第二条'));
    await settle(controller);
    expect(controller.state.conflict, isNotNull);

    await controller.overwriteDisk();
    await settle(controller);
    expect(controller.state.conflict, isNull);
    final content =
        await VaultStorage.readVaultFile('我的记录/每日卡片/2026/08/2026-08-21.md');
    expect(content, contains('第一条'));
    expect(content, contains('第二条'));
  });
}
