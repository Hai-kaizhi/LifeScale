import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/model.dart';
import 'package:lifescale_mobile/features/today/data/today_repository.dart';
import 'package:lifescale_mobile/features/today/domain/today_state.dart';
import 'package:lifescale_mobile/features/today/presentation/today_controller.dart';

/// 单元测试：TodayController（R-113 latest-wins、失败不打断；
/// R-114 冲突进入确认而非覆盖；R-115 后台冲刷）。
///
/// 用 [_FakeRepo] 替换真实仓储，聚焦 controller 业务规则。
void main() {
  late _FakeRepo repo;
  late TodayController controller;

  setUp(() {
    repo = _FakeRepo();
    controller = TodayController(repo, 'lifescale-vault');
  });

  ScheduleItem task(String content, {bool completed = false}) => ScheduleItem(
    id: 'derived-schedule:task-${content.hashCode}',
    content: content,
    time: {'mode': 'range', 'start': '09:00', 'end': '10:00'},
    category: 'work',
    kind: 'task',
    completed: completed,
    isFocus: false,
  );

  group('R-112 load + 增删', () {
    test('load 当日文件不存在→draft 为空记录，status ready', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      await controller.load('2026-08-05');
      expect(controller.state.status, TodayStatus.ready);
      expect(controller.state.draft, isNotNull);
      expect(controller.state.draft!.schedules, isEmpty);
    });

    test('addSchedule 后草稿含新项，保存成功 dirty 清除', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      await controller.load('2026-08-05');
      await controller.addSchedule(task('写测试'));
      // 草稿含新项。
      expect(
        controller.state.draft!.schedules.any((s) => s.content == '写测试'),
        isTrue,
      );
      // 保存成功后 dirty 清除、lastSavedFingerprint 更新。
      expect(controller.state.dirty, isFalse);
      expect(controller.state.lastSavedFingerprint, isNotNull);
    });
  });

  group('R-113 latest-wins + 不打断输入', () {
    test('连续两次保存：旧结果不覆盖新草稿（R113-3）', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      // 让保存有延迟，便于并发。
      repo.saveDelay = const Duration(milliseconds: 50);
      await controller.load('2026-08-05');
      await controller.addSchedule(task('第一'));
      // 立刻再改：第一次保存还没回来。
      await controller.addSchedule(task('第二'));
      // 等待所有保存完成。
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // 最终草稿含两条（latest-wins 不丢）。
      expect(controller.state.draft!.schedules.length, 2);
    });

    test('保存失败不打断：草稿保留、dirty 仍 true（R113-6 + R114-1）', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      repo.saveResultFactory = () => const SaveError(message: '磁盘满');
      await controller.load('2026-08-05');
      await controller.addSchedule(task('第一'));
      // 失败：草稿不丢，提示出现。
      expect(
        controller.state.draft!.schedules.any((s) => s.content == '第一'),
        isTrue,
      );
      expect(controller.state.message, contains('保存失败'));
    });
  });

  group('R-114 冲突进入确认而非覆盖（R114-2）', () {
    test('保存返回 conflict→state.conflict.pending 且磁盘未被覆盖', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      // 第一次保存成功。
      await controller.load('2026-08-05');
      await controller.addSchedule(task('第一'));
      // 第二次保存返回冲突。
      repo.saveResultFactory = () => const SaveConflict(
        diskContent: '外部内容',
        localDraftContent: '本地草稿',
        diskFingerprint: null,
      );
      await controller.addSchedule(task('第二'));
      expect(controller.state.conflict.isPending, isTrue);
      expect(controller.state.message, contains('外部修改'));
      // 草稿仍保留两处编辑。
      expect(controller.state.draft!.schedules.length, 2);
    });

    test('resolveConflictLoadDisk→重新 load（丢弃草稿差异，R114-3）', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      await controller.load('2026-08-05');
      await controller.addSchedule(task('第一'));
      repo.saveResultFactory = () => const SaveConflict(
        diskContent: 'x',
        localDraftContent: 'y',
        diskFingerprint: null,
      );
      await controller.addSchedule(task('第二'));
      expect(controller.state.conflict.isPending, isTrue);
      // 用户选择载入最新版。
      repo.loadResult = TodayRecord.loaded(
        record: DailyRecord.empty(
          vaultId: 'v',
          date: '2026-08-05',
          artifactPath: 'p',
        ),
        fingerprint: FileFingerprint(mtimeMillis: 1, contentHash: 'h'),
      );
      await controller.resolveConflictLoadDisk();
      expect(controller.state.conflict.isPending, isFalse);
      // 载入磁盘版后草稿为空（load 的内容）。
      expect(controller.state.draft!.schedules, isEmpty);
    });
  });

  group('R-115 后台冲刷', () {
    test('dirty 时 flushOnBackground 触发保存（R115-1）', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      await controller.load('2026-08-05');
      await controller.addSchedule(task('第一'));
      // 保存已成功，dirty=false。再制造一个 dirty。
      repo.saveResultFactory = () => const SaveError(message: '失败保留草稿');
      await controller.addSchedule(task('第二'));
      expect(controller.state.dirty, isTrue);
      // 恢复成功保存，模拟后台冲刷。
      repo.saveResultFactory = null;
      repo.saveDelay = Duration.zero;
      await controller.flushOnBackground();
      expect(controller.state.dirty, isFalse);
    });

    test('无 dirty 时 flushOnBackground 不触发保存（R115-1）', () async {
      repo.loadResult = TodayRecord.absent(path: 'p');
      await controller.load('2026-08-05');
      final saveCallsBefore = repo.saveCalls;
      await controller.flushOnBackground();
      expect(repo.saveCalls, saveCallsBefore);
    });
  });
}

/// 假仓储：可控地返回 load/save 结果。
class _FakeRepo implements TodayRepository {
  TodayRecord loadResult = TodayRecord.absent(path: 'p');
  SaveResult Function()? saveResultFactory;
  Duration saveDelay = Duration.zero;
  int saveCalls = 0;

  @override
  Future<TodayRecord> load({
    required String vaultId,
    required String date,
  }) async {
    return loadResult;
  }

  @override
  Future<SaveResult> save({
    required String date,
    required DailyRecord record,
    required FileFingerprint? expectedFingerprint,
  }) async {
    saveCalls++;
    if (saveDelay > Duration.zero) {
      await Future<void>.delayed(saveDelay);
    }
    if (saveResultFactory != null) return saveResultFactory!();
    // 默认成功，返回稳定指纹。
    return SaveOk(
      newFingerprint: FileFingerprint(
        mtimeMillis: DateTime.now().millisecondsSinceEpoch,
        contentHash: 'hash-$saveCalls',
      ),
    );
  }
}
