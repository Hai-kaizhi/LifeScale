import '../../../core/contract/fingerprint.dart';
import '../../../core/contract/markdown_codec.dart';
import '../../../core/contract/model.dart';
import '../../../core/contract/paths.dart';
import '../../../core/service/file_kernel_service.dart';

/// 今日记录仓储（R-112 / R-114）。
///
/// 读当日 Markdown → [parseDailyCard] → [DailyRecord]；
/// 改 → [renderDailyCard] → [FileKernelService.write]（带预期指纹校验）。
///
/// 首次业务输入建文件：当日文件不存在时 [expectedFingerprint=null]，首次保存即创建（R112-2）。
/// 文件被外部修改时返回 [SaveConflict]（含磁盘最新版与本地草稿），由上层进入显式冲突确认（R114-2）。
///
/// 不直接访问文件系统——所有读写经 [FileKernelService]，是 feature 层唯一的写入网关。
class TodayRepository {
  TodayRepository(this._kernel);

  final FileKernelService _kernel;

  /// 加载当日记录。
  ///
  /// 文件不存在返回 [TodayRecord.absent]，调用方首次输入时按模板创建。
  /// 解析失败返回 [TodayRecord.corrupt]（含错误信息，定位文件）。
  Future<TodayRecord> load({
    required String vaultId,
    required String date,
  }) async {
    final path = dailyCardPath(date);
    final read = await _kernel.read(path);
    if (read == null) {
      return TodayRecord.absent(path: path);
    }
    final parsed = parseDailyCard(
      vaultId: vaultId,
      date: date,
      path: path,
      source: read.content,
    );
    if (parsed.isError) {
      return TodayRecord.corrupt(
        path: path,
        error: parsed.error!,
        fingerprint: read.fingerprint,
      );
    }
    return TodayRecord.loaded(
      record: parsed.record!,
      fingerprint: read.fingerprint,
    );
  }

  /// 保存当日记录（原子写回，R-112）。
  ///
  /// [expectedFingerprint]：null 表示期望文件不存在（首次创建）；非 null 必须与磁盘一致。
  /// 返回 [SaveOk]（含新指纹）/ [SaveConflict]（含磁盘最新版与本地草稿）/ [SaveError]。
  Future<SaveResult> save({
    required String date,
    required DailyRecord record,
    required FileFingerprint? expectedFingerprint,
  }) async {
    final path = dailyCardPath(date);
    final md = renderDailyCard(record);
    final result = await _kernel.write(
      relativePath: path,
      content: md,
      expectedFingerprint: expectedFingerprint,
    );
    return switch (result) {
      WriteSuccess(:final fingerprint) => SaveOk(newFingerprint: fingerprint),
      WriteConflict(:final diskLatest, :final localDraft) => SaveConflict(
        diskContent: diskLatest?.content,
        localDraftContent: localDraft,
        diskFingerprint: diskLatest?.fingerprint,
      ),
      WriteError(:final message) => SaveError(message: message),
    };
  }
}

/// 加载结果。
sealed class TodayRecord {
  const TodayRecord();

  /// 文件不存在（首次输入时创建）。
  factory TodayRecord.absent({required String path}) = TodayRecordAbsent;

  /// 文件解析失败（结构破损，定位文件，R106）。
  factory TodayRecord.corrupt({
    required String path,
    required String error,
    required FileFingerprint fingerprint,
  }) = TodayRecordCorrupt;

  /// 加载成功。
  factory TodayRecord.loaded({
    required DailyRecord record,
    required FileFingerprint fingerprint,
  }) = TodayRecordLoaded;
}

class TodayRecordAbsent extends TodayRecord {
  const TodayRecordAbsent({required this.path});
  final String path;
}

class TodayRecordCorrupt extends TodayRecord {
  const TodayRecordCorrupt({
    required this.path,
    required this.error,
    required this.fingerprint,
  });
  final String path;
  final String error;
  final FileFingerprint fingerprint;
}

class TodayRecordLoaded extends TodayRecord {
  const TodayRecordLoaded({required this.record, required this.fingerprint});
  final DailyRecord record;
  final FileFingerprint fingerprint;
}

/// 保存结果。
sealed class SaveResult {
  const SaveResult();
}

class SaveOk extends SaveResult {
  const SaveOk({required this.newFingerprint});
  final FileFingerprint newFingerprint;
}

/// 写冲突（R-114）：同时返回磁盘最新版与本地草稿，由用户决断，不自动覆盖。
class SaveConflict extends SaveResult {
  const SaveConflict({
    required this.diskContent,
    required this.localDraftContent,
    required this.diskFingerprint,
  });

  /// 磁盘最新内容（可能为 null——文件已被删除）。
  final String? diskContent;
  final String localDraftContent;
  final FileFingerprint? diskFingerprint;
}

class SaveError extends SaveResult {
  const SaveError({required this.message});
  final String message;
}
