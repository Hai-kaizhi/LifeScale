import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';
import 'package:lifescale_mobile/features/plan/data/plan_repository.dart';

import '../test_env.dart';

void main() {
  late TestEnv env;
  late PlanRepository repository;

  setUp(() async {
    env = await TestEnv.setUp();
    repository = PlanRepository(FileKernelService());
  });

  tearDown(() => env.tearDown());

  test('计划首次创建、原文重开与外部冲突', () async {
    const period = PlanPeriod(kind: PlanKind.week, key: '2026-W33');
    const source = '自由正文\n\n- [ ] 保留我\n';
    final created = await repository.save(period, source, null);
    expect(created, isA<PlanSaved>());
    final loaded = await repository.load(period);
    expect(loaded!.document.source, source);

    await VaultStorage.writeVaultFile(planPath(period)!, '外部版本\n');
    final conflict = await repository.save(
      period,
      '本地草稿\n',
      (created as PlanSaved).file.fingerprint,
    );
    expect(conflict, isA<PlanConflict>());
    expect((conflict as PlanConflict).draft, '本地草稿\n');
    expect(conflict.disk!.document.source, '外部版本\n');
  });

  test('跨年滚动只追加选中的未完成项并去重', () async {
    const sourcePeriod = PlanPeriod(kind: PlanKind.week, key: '2020-W53');
    const targetPeriod = PlanPeriod(kind: PlanKind.week, key: '2021-W01');
    final source = await repository.save(
      sourcePeriod,
      '- [ ] A\n- [ ] B\n- [x] C\n',
      null,
    );
    await repository.save(targetPeriod, '- [ ] A\n', null);
    final sourceFile = (source as PlanSaved).file;
    final result = await repository.rollover(sourceFile, [1, 2, 3]);
    expect(result.ok, isTrue);
    expect(result.message, contains('已滚动 1 项'));
    final target = await repository.load(targetPeriod);
    expect(target!.document.source, contains('- [ ] B'));
    expect(
      RegExp(r'- \[ \] A').allMatches(target.document.source),
      hasLength(1),
    );
    expect(target.document.source, isNot(contains('- [ ] C')));
  });
}
