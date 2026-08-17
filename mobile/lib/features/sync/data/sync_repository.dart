import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:lifescale_mobile/core/service/api_client.dart';
import 'package:lifescale_mobile/core/service/api_exception.dart';
import 'package:lifescale_mobile/core/service/sync_service.dart';
import 'sync_model.dart';

/// 云同步仓储（v0.4.0 R-INF-209 / R-144 + v0.4.1 增量同步闭环 R-145/R-147）。
///
/// 照 AccountRepository 范式：注入 ApiClient，sealed result 供 controller 穷举分支。
/// 401（访问令牌过期）由上层 controller 以刷新令牌轮换后重试。
///
/// v0.4.1：uploadFile 改走后端流式中转（POST /sync/objects/{id}/content），
/// 新增 getChanges/downloadContent/deleteObject/ack/getQuota 增量方法。
class SyncRepository {
  SyncRepository(this._api);

  final ApiClient _api;

  /// 查询状态不会创建仓库；配额资格与设备同步开关分层返回。
  Future<SyncCloudStatus?> getStatus({required String accessToken}) async {
    try {
      final data = await _api.authedGet('/sync/status', accessToken: accessToken);
      return data == null ? null : SyncCloudStatus.fromJson(data);
    } on ApiException catch (_) {
      return null;
    }
  }

  /// 获取/初始化云端仓库（GET /sync/vault）。
  Future<VaultResult> getVault({required String accessToken}) async {
    try {
      final data = await _api.authedGet('/sync/vault', accessToken: accessToken);
      if (data == null) return const VaultError(code: ResultCode.unknown, message: '仓库信息为空');
      return VaultSuccess(vault: VaultInfo.fromJson(data));
    } on ApiException catch (e) {
      return VaultError(code: e.code, message: e.message);
    }
  }

  Future<SyncManifest?> getManifest({required String accessToken}) async {
    try {
      final data = await _api.authedGet('/sync/manifest', accessToken: accessToken);
      return data == null ? null : SyncManifest.fromJson(data);
    } on ApiException catch (_) {
      return null;
    }
  }

  /// 首次分析（POST /sync/analysis）。分析阶段不写任何对象正文（R144-1）。
  Future<AnalysisResult> analyze({
    required String accessToken,
    required List<LocalManifestEntry> localEntries,
  }) async {
    try {
      final data = await _api.authedPost(
        '/sync/analysis',
        accessToken: accessToken,
        body: {
          'localEntries': localEntries.map((e) => e.toJson()).toList(),
        },
      );
      if (data == null) return const AnalysisError(code: ResultCode.unknown, message: '分析结果为空');
      return AnalysisSuccess(analysis: AnalysisInfo.fromJson(data));
    } on ApiException catch (e) {
      return AnalysisError(code: e.code, message: e.message);
    }
  }

  /// 建立首次同步基线（POST /sync/commit-baseline）。
  Future<SyncSimpleResult> commitBaseline({
    required String accessToken,
    required String path,
    required String mutationId,
  }) async {
    try {
      await _api.authedPost(
        '/sync/commit-baseline',
        accessToken: accessToken,
        body: {'path': path, 'mutationId': mutationId},
      );
      return const SyncSimpleOk();
    } on ApiException catch (e) {
      return SyncSimpleError(code: e.code, message: e.message);
    }
  }

  /// 关闭云同步（POST /sync/disable，可选清除云端数据）。
  Future<DisableResult> disableSync({
    required String accessToken,
    required bool clearCloud,
  }) async {
    try {
      final data = await _api.authedPost(
        '/sync/disable',
        accessToken: accessToken,
        body: {'clearCloud': clearCloud},
      );
      return DisableSuccess(
        status: data?['status'] as String? ?? (clearCloud ? 'CLEARED' : 'PAUSED'),
        cleared: data?['cleared'] as bool? ?? clearCloud,
      );
    } on ApiException catch (e) {
      return DisableError(code: e.code, message: e.message);
    }
  }

  /// 上传单个文件（v0.4.1 改为后端流式中转，R-145）。
  ///
  /// 本地存储模式：POST /sync/objects/{id}/content，body=文件字节，参数走 query string。
  /// 后端一次性完成落盘 + 版本元数据 + revision。失败抛 ApiException。
  Future<UploadResult> uploadFile({
    required String accessToken,
    required LocalManifestEntry entry,
    required List<int> content,
    String? objectId,
    int baseVersion = 0,
    String? mutationId,
  }) async {
    final stableObjectId = objectId ?? 'obj_${DateTime.now().microsecondsSinceEpoch}';
    final stableMutationId = mutationId ?? 'upload:$stableObjectId:${entry.contentHash}';
    final query = <String, String>{
      'path': entry.path,
      'contentHash': entry.contentHash,
      'size': entry.size.toString(),
      'mutationId': stableMutationId,
      'operation': 'UPLOAD',
      'baseVersion': baseVersion.toString(),
    };
    if (entry.mediaType.isNotEmpty) query['mediaType'] = entry.mediaType;
    final qs = query.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&');
    final path = '/sync/objects/$stableObjectId/content?$qs';

    try {
      final dio = Dio(BaseOptions(baseUrl: _api.baseUrl, responseType: ResponseType.json));
      final response = await dio.post<dynamic>(
        path,
        data: Stream.fromIterable([Uint8List.fromList(content)]),
        options: Options(
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/octet-stream',
            'Content-Length': content.length,
          },
          validateStatus: (_) => true,
        ),
      );
      final raw = response.data;
      if (raw is! Map) return const UploadError(code: ResultCode.unknown, message: '上传响应无效');
      final code = raw['code'] is int ? raw['code'] as int : int.tryParse('${raw['code']}') ?? -1;
      if (code != 0) return UploadError(code: code, message: raw['message']?.toString() ?? '上传失败');
      final data = raw['data'];
      if (data is! Map) return const UploadError(code: ResultCode.unknown, message: '上传结果为空');
      return UploadSuccess(info: CommitObjectInfo.fromJson(Map<String, dynamic>.from(data)));
    } on DioException catch (_) {
      return const UploadError(code: ResultCode.unknown, message: '网络异常，请稍后重试');
    } catch (_) {
      return const UploadError(code: ResultCode.unknown, message: '上传失败，请稍后重试');
    }
  }

  // ===== v0.4.1 增量同步闭环（R-147/R-146/R-150）=====

  /// 拉取增量 changeset（revision 游标模型，R-147）。
  Future<ChangesetResult> getChanges({
    required String accessToken,
    required int cursor,
  }) async {
    try {
      final data = await _api.authedGet(
        '/sync/changes?cursor=$cursor',
        accessToken: accessToken,
      );
      if (data == null) return const ChangesetError(code: ResultCode.unknown, message: 'changeset 为空');
      return ChangesetSuccess(changeset: ChangesetResponse.fromJson(data));
    } on ApiException catch (e) {
      return ChangesetError(code: e.code, message: e.message);
    }
  }

  /// 流式下载对象正文（R-147）。返回字节列表；失败抛 ApiException。
  Future<List<int>> downloadContent({
    required String accessToken,
    required String objectId,
    int? versionNo,
  }) async {
    final query = versionNo == null ? '' : '?versionNo=$versionNo';
    final dio = Dio(BaseOptions(baseUrl: _api.baseUrl, responseType: ResponseType.bytes));
    final response = await dio.get<List<int>>(
      '/sync/objects/$objectId/content$query',
      options: Options(
        headers: {'Authorization': 'Bearer $accessToken'},
        validateStatus: (_) => true,
      ),
    );
    final data = response.data;
    if (data == null || response.statusCode != 200) {
      throw const ApiException(code: ResultCode.unknown, message: '下载失败');
    }
    return data;
  }

  /// 删除对象（tombstone，R-150）。
  Future<SyncSimpleResult> deleteObject({
    required String accessToken,
    required String objectId,
    required String mutationId,
    required String path,
  }) async {
    try {
      final dio = Dio(BaseOptions(baseUrl: _api.baseUrl, responseType: ResponseType.json));
      final response = await dio.delete<dynamic>(
        '/sync/objects/$objectId',
        data: {'mutationId': mutationId, 'path': path},
        options: Options(
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          validateStatus: (_) => true,
        ),
      );
      final raw = response.data;
      final code = raw is Map ? raw['code'] : null;
      final intCode = code is int ? code : int.tryParse(code?.toString() ?? '') ?? -1;
      if (intCode == 0) return const SyncSimpleOk();
      final msg = raw is Map ? (raw['message']?.toString() ?? '删除失败') : '删除失败';
      return SyncSimpleError(code: intCode, message: msg);
    } on DioException catch (_) {
      return const SyncSimpleError(code: ResultCode.unknown, message: '网络异常，请稍后重试');
    } catch (_) {
      return const SyncSimpleError(code: ResultCode.unknown, message: '网络异常，请稍后重试');
    }
  }

  /// 确认游标（R-147）。
  Future<SyncSimpleResult> ack({
    required String accessToken,
    required int cursor,
  }) async {
    try {
      await _api.authedPost(
        '/sync/ack?cursor=$cursor',
        accessToken: accessToken,
      );
      return const SyncSimpleOk();
    } on ApiException catch (e) {
      return SyncSimpleError(code: e.code, message: e.message);
    }
  }

  /// 查询配额（R-146）。
  Future<QuotaInfo?> getQuota({required String accessToken}) async {
    try {
      final data = await _api.authedGet('/sync/quota', accessToken: accessToken);
      if (data == null) return null;
      return QuotaInfo.fromJson(data);
    } on ApiException catch (_) {
      return null;
    }
  }

  // ===== 里程碑 2：版本历史与回滚（R-153）+ 冲突处理（R-148/149/150）=====

  /// 查询文件版本历史（90 天窗口）。
  Future<VersionHistoryResponse?> listVersions({
    required String accessToken,
    required String objectId,
  }) async {
    try {
      final data = await _api.authedGet(
        '/sync/objects/$objectId/versions',
        accessToken: accessToken,
      );
      if (data == null) return null;
      return VersionHistoryResponse.fromJson(data);
    } on ApiException catch (_) {
      return null;
    }
  }

  /// 快照式回滚（R-153）。
  Future<SyncSimpleResult> rollback({
    required String accessToken,
    required String objectId,
    required int targetVersionNo,
    required String mutationId,
  }) async {
    try {
      await _api.authedPost(
        '/sync/objects/$objectId/rollback',
        accessToken: accessToken,
        body: {'targetVersionNo': targetVersionNo, 'mutationId': mutationId},
      );
      return const SyncSimpleOk();
    } on ApiException catch (e) {
      return SyncSimpleError(code: e.code, message: e.message);
    }
  }

  /// 列出待裁决冲突（R-148/149/150）。
  Future<ConflictListResponse?> listConflicts({required String accessToken}) async {
    try {
      final data = await _api.authedGet('/sync/conflicts', accessToken: accessToken);
      if (data == null) return null;
      return ConflictListResponse.fromJson(data);
    } on ApiException catch (_) {
      return null;
    }
  }

  /// 裁决冲突（R-148/149/150）。
  Future<ConflictResolveResult> resolveConflict({
    required String accessToken,
    required int conflictId,
    required String action,
  }) async {
    try {
      final data = await _api.authedPost(
        '/sync/conflicts/$conflictId/resolve',
        accessToken: accessToken,
        body: {'action': action},
      );
      if (data == null) {
        return const ConflictResolveError(code: ResultCode.unknown, message: '冲突裁决结果为空');
      }
      return ConflictResolveSuccess(info: ConflictResolutionInfo.fromJson(data));
    } on ApiException catch (e) {
      return ConflictResolveError(code: e.code, message: e.message);
    }
  }

  /// 注销账号并清除云端数据（R-154，本地文件保留）。
  Future<SyncSimpleResult> deleteAccount({required String accessToken}) async {
    try {
      await _api.authedPost('/users/me/delete', accessToken: accessToken);
      return const SyncSimpleOk();
    } on ApiException catch (e) {
      return SyncSimpleError(code: e.code, message: e.message);
    }
  }

  // ===== V9 空目录同步（完全同步）=====

  /// 记录空目录条目（UPSERT，DIR revision）。
  Future<SyncSimpleResult> upsertDir({
    required String accessToken,
    required String dirPath,
    required String mutationId,
  }) async {
    try {
      final dio = Dio(BaseOptions(baseUrl: _api.baseUrl, responseType: ResponseType.json));
      final response = await dio.put<dynamic>(
        '/sync/dirs',
        data: {'path': dirPath, 'mutationId': mutationId},
        options: Options(
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          validateStatus: (_) => true,
        ),
      );
      final raw = response.data;
      final code = raw is Map ? raw['code'] : null;
      final intCode = code is int ? code : int.tryParse(code?.toString() ?? '') ?? -1;
      if (intCode == 0) return const SyncSimpleOk();
      final msg = raw is Map ? (raw['message']?.toString() ?? '目录同步失败') : '目录同步失败';
      return SyncSimpleError(code: intCode, message: msg);
    } on DioException catch (_) {
      return const SyncSimpleError(code: ResultCode.unknown, message: '网络异常，请稍后重试');
    } catch (_) {
      return const SyncSimpleError(code: ResultCode.unknown, message: '网络异常，请稍后重试');
    }
  }

  /// 标记空目录条目删除（DIR_DELETE revision）。
  Future<SyncSimpleResult> deleteDir({
    required String accessToken,
    required String dirPath,
    required String mutationId,
  }) async {
    try {
      final dio = Dio(BaseOptions(baseUrl: _api.baseUrl, responseType: ResponseType.json));
      final response = await dio.delete<dynamic>(
        '/sync/dirs',
        data: {'path': dirPath, 'mutationId': mutationId},
        options: Options(
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          validateStatus: (_) => true,
        ),
      );
      final raw = response.data;
      final code = raw is Map ? raw['code'] : null;
      final intCode = code is int ? code : int.tryParse(code?.toString() ?? '') ?? -1;
      if (intCode == 0) return const SyncSimpleOk();
      final msg = raw is Map ? (raw['message']?.toString() ?? '目录删除失败') : '目录删除失败';
      return SyncSimpleError(code: intCode, message: msg);
    } on DioException catch (_) {
      return const SyncSimpleError(code: ResultCode.unknown, message: '网络异常，请稍后重试');
    } catch (_) {
      return const SyncSimpleError(code: ResultCode.unknown, message: '网络异常，请稍后重试');
    }
  }

  /// 查询全部活跃空目录清单（启动补齐用，V9）。
  Future<List<String>?> listDirs({required String accessToken}) async {
    try {
      final dio = Dio(BaseOptions(baseUrl: _api.baseUrl, responseType: ResponseType.json));
      final response = await dio.get<dynamic>(
        '/sync/dirs',
        options: Options(
          headers: {'Authorization': 'Bearer $accessToken'},
          validateStatus: (_) => true,
        ),
      );
      final raw = response.data;
      if (raw is! Map) return null;
      final code = raw['code'];
      if (code is int && code != 0) return null;
      final list = raw['data'];
      if (list is List) return list.map((e) => e.toString()).toList();
      return null;
    } catch (_) {
      return null;
    }
  }
}

// ── sealed results ──

sealed class VaultResult {
  const VaultResult();
}

class VaultSuccess extends VaultResult {
  const VaultSuccess({required this.vault});
  final VaultInfo vault;
}

class VaultError extends VaultResult {
  const VaultError({required this.code, required this.message});
  final int code;
  final String message;
}

sealed class AnalysisResult {
  const AnalysisResult();
}

class AnalysisSuccess extends AnalysisResult {
  const AnalysisSuccess({required this.analysis});
  final AnalysisInfo analysis;
}

class AnalysisError extends AnalysisResult {
  const AnalysisError({required this.code, required this.message});
  final int code;
  final String message;
}

sealed class SyncSimpleResult {
  const SyncSimpleResult();
}

class SyncSimpleOk extends SyncSimpleResult {
  const SyncSimpleOk();
}

class SyncSimpleError extends SyncSimpleResult {
  const SyncSimpleError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 关闭云同步结果（sealed）。
sealed class DisableResult {
  const DisableResult();
}

class DisableSuccess extends DisableResult {
  const DisableSuccess({required this.status, required this.cleared});
  final String status;
  final bool cleared;
}

class DisableError extends DisableResult {
  const DisableError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 增量 changeset 结果（sealed，R-147）。
sealed class ChangesetResult {
  const ChangesetResult();
}

class ChangesetSuccess extends ChangesetResult {
  const ChangesetSuccess({required this.changeset});
  final ChangesetResponse changeset;
}

class ChangesetError extends ChangesetResult {
  const ChangesetError({required this.code, required this.message});
  final int code;
  final String message;
}

sealed class UploadResult {
  const UploadResult();
}

class UploadSuccess extends UploadResult {
  const UploadSuccess({required this.info});
  final CommitObjectInfo info;
}

class UploadError extends UploadResult {
  const UploadError({required this.code, required this.message});
  final int code;
  final String message;
}

sealed class ConflictResolveResult {
  const ConflictResolveResult();
}

class ConflictResolveSuccess extends ConflictResolveResult {
  const ConflictResolveSuccess({required this.info});
  final ConflictResolutionInfo info;
}

class ConflictResolveError extends ConflictResolveResult {
  const ConflictResolveError({required this.code, required this.message});
  final int code;
  final String message;
}
