import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/markdown_codec.dart';
import 'package:lifescale_mobile/core/contract/model.dart';
import 'package:lifescale_mobile/core/contract/paths.dart';
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';
import 'package:lifescale_mobile/features/today/data/today_repository.dart';

import '../test_env.dart';

/// 单元测试：TodayRepository（R-112 四类 CRUD + 首次建文件 + 往返一致；
/// R-114 冲突返回 diskLatest+localDraft、重试、相同 mtime 不同内容）。
void main() {
  late TestEnv env;
  late FileKernelService kernel;
  late TodayRepository repo;

  setUp(() async {
    env = await TestEnv.setUp();
    kernel = FileKernelService();
    repo = TodayRepository(kernel);
  });

  tearDown(() async {
    await env.tearDown();
  });

  const vaultId = 'lifescale-vault';
  const date = '2026-08-05';

  ScheduleItem taskItem(String content, {bool completed = false}) =>
      ScheduleItem(
        id: '',
        content: content,
        time: {'mode': 'range', 'start': '09:00', 'end': '10:00'},
        category: 'work',
        kind: 'task',
        completed: completed,
        isFocus: false,
      );

  group('R-112 load', () {
    test('当日文件不存在→absent', () async {
      final result = await repo.load(vaultId: vaultId, date: date);
      expect(result, isA<TodayRecordAbsent>());
    });

    test('文件存在→loaded 返回记录与指纹', () async {
      // 先用内核写一份当日卡片。
      final record = DailyRecord.empty(
        vaultId: vaultId,
        date: date,
        artifactPath: dailyCardPath(date),
      );
      final md = renderDailyCard(record);
      await kernel.write(
        relativePath: dailyCardPath(date),
        content: md,
        expectedFingerprint: null,
      );

      final result = await repo.load(vaultId: vaultId, date: date);
      expect(result, isA<TodayRecordLoaded>());
      final loaded = result as TodayRecordLoaded;
      expect(loaded.record.date, date);
      expect(loaded.fingerprint.contentHash, isNotEmpty);
    });

    test('文件结构破损→corrupt（含错误信息与指纹）', () async {
      // 写一份缺标题的破损文件。
      await kernel.write(
        relativePath: dailyCardPath(date),
        content: '# $date\n\n只有标题，缺四段标题',
        expectedFingerprint: null,
      );
      final result = await repo.load(vaultId: vaultId, date: date);
      expect(result, isA<TodayRecordCorrupt>());
      final corrupt = result as TodayRecordCorrupt;
      expect(corrupt.error, contains('缺少必需标题'));
      expect(corrupt.fingerprint.contentHash, isNotEmpty);
    });
  });

  group('R-112 save 首次建文件 + 往返一致（R112-2）', () {
    test('首次保存（expectedFingerprint=null）建文件并返回新指纹', () async {
      final record = DailyRecord.empty(
        vaultId: vaultId,
        date: date,
        artifactPath: dailyCardPath(date),
      ).copyWithSchedules([taskItem('写测试')]);
      final result = await repo.save(
        date: date,
        record: record,
        expectedFingerprint: null,
      );
      expect(result, isA<SaveOk>());
      expect((result as SaveOk).newFingerprint.contentHash, isNotEmpty);
    });

    test('四类记录往返一致：写回后重读，内容语义一致（AC-D7-1-1 基础）', () async {
      final record =
          DailyRecord.empty(
                vaultId: vaultId,
                date: date,
                artifactPath: dailyCardPath(date),
              )
              .copyWithSchedules([
                taskItem('产品评审'),
                ScheduleItem(
                  id: '',
                  content: '取快递',
                  time: {'mode': 'unscheduled'},
                  category: 'life',
                  kind: 'record',
                  completed: false,
                  isFocus: false,
                ),
              ])
              .copyWithQuickNotes([
                QuickNote(id: '', content: '一个想法', createdAt: ''),
              ])
              .copyWithReview(
                ReviewProgress(content: '今天很有收获', completed: true),
              );

      final saveResult = await repo.save(
        date: date,
        record: record,
        expectedFingerprint: null,
      );
      expect(saveResult, isA<SaveOk>());

      // 重读。
      final reload = await repo.load(vaultId: vaultId, date: date);
      expect(reload, isA<TodayRecordLoaded>());
      final loaded = (reload as TodayRecordLoaded).record;
      expect(loaded.schedules.length, 2);
      expect(loaded.schedules.any((s) => s.content == '产品评审'), isTrue);
      expect(loaded.schedules.any((s) => s.content == '取快递'), isTrue);
      expect(loaded.quickNotes.length, 1);
      expect(loaded.quickNotes.first.content, '一个想法');
      expect(loaded.review.content, '今天很有收获');
    });
  });

  group('R-114 冲突：外部修改阻断覆盖（AC-D7-1-3）', () {
    test('文件被外部修改→返回 SaveConflict 含 diskLatest 与 localDraft', () async {
      // 先保存一次。
      final record = DailyRecord.empty(
        vaultId: vaultId,
        date: date,
        artifactPath: dailyCardPath(date),
      ).copyWithSchedules([taskItem('v1')]);
      final first = await repo.save(
        date: date,
        record: record,
        expectedFingerprint: null,
      );
      expect(first, isA<SaveOk>());
      final firstFp = (first as SaveOk).newFingerprint;

      // 外部修改文件。
      final externalRecord = DailyRecord.empty(
        vaultId: vaultId,
        date: date,
        artifactPath: dailyCardPath(date),
      ).copyWithSchedules([taskItem('外部修改')]);
      await env.writeExternalFile(
        dailyCardPath(date),
        renderDailyCard(externalRecord),
      );

      // 带 firstFp 写入应检测到冲突（不自动覆盖，R114-2）。
      final conflict = await repo.save(
        date: date,
        record: record.copyWithSchedules([taskItem('v2')]),
        expectedFingerprint: firstFp,
      );
      expect(conflict, isA<SaveConflict>());
      final c = conflict as SaveConflict;
      expect(c.diskContent, contains('外部修改'));
      expect(c.localDraftContent, contains('v2'));
      expect(c.diskFingerprint, isNotNull);
    });

    test('冲突后用户选择重试→以最新磁盘为基线成功写入（R114-1/6）', () async {
      // 初次保存。
      final record = DailyRecord.empty(
        vaultId: vaultId,
        date: date,
        artifactPath: dailyCardPath(date),
      ).copyWithSchedules([taskItem('v1')]);
      final first = await repo.save(
        date: date,
        record: record,
        expectedFingerprint: null,
      );
      final firstFp = (first as SaveOk).newFingerprint;

      // 外部修改后冲突。
      await env.writeExternalFile(dailyCardPath(date), '外部内容');
      final conflict = await repo.save(
        date: date,
        record: record,
        expectedFingerprint: firstFp,
      );
      expect(conflict, isA<SaveConflict>());

      // 重试：重新读磁盘取得当前指纹为预期。
      final fresh = await repo.load(vaultId: vaultId, date: date);
      final baseline = fresh is TodayRecordCorrupt
          ? fresh.fingerprint
          : (fresh is TodayRecordLoaded ? fresh.fingerprint : null);
      final retry = await repo.save(
        date: date,
        record: record.copyWithSchedules([taskItem('重试写入')]),
        expectedFingerprint: baseline,
      );
      expect(retry, isA<SaveOk>());
    });
  });
}

/// DailyRecord 扩展：便于测试构造（不污染契约层）。
extension TestDailyRecordCopy on DailyRecord {
  DailyRecord copyWithSchedules(List<ScheduleItem> schedules) => DailyRecord(
    id: id,
    vaultId: vaultId,
    date: date,
    schedules: schedules,
    quickNotes: quickNotes,
    review: review,
    status: status,
    revision: revision,
    artifactPath: artifactPath,
    projectionStatus: projectionStatus,
  );

  DailyRecord copyWithQuickNotes(List<QuickNote> notes) => DailyRecord(
    id: id,
    vaultId: vaultId,
    date: date,
    schedules: schedules,
    quickNotes: notes,
    review: review,
    status: status,
    revision: revision,
    artifactPath: artifactPath,
    projectionStatus: projectionStatus,
  );

  DailyRecord copyWithReview(ReviewProgress r) => DailyRecord(
    id: id,
    vaultId: vaultId,
    date: date,
    schedules: schedules,
    quickNotes: quickNotes,
    review: r,
    status: status,
    revision: revision,
    artifactPath: artifactPath,
    projectionStatus: projectionStatus,
  );
}
