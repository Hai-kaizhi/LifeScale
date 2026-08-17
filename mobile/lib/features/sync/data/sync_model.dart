// 云同步域数据模型（v0.4.0，R-INF-209 / R-144）。
// 与桌面 camelCase 契约及后端 DTO 对齐。

/// 仓库信息响应（GET /sync/vault）。
class VaultInfo {
  final String vaultId;
  final String status;
  final String cursor;
  final int quotaUsed;
  final int quotaLimit;
  const VaultInfo({
    required this.vaultId,
    required this.status,
    required this.cursor,
    required this.quotaUsed,
    required this.quotaLimit,
  });

  factory VaultInfo.fromJson(Map<String, dynamic> json) => VaultInfo(
        vaultId: json['vaultId'] as String? ?? '',
        status: json['status'] as String? ?? 'UNINITIALIZED',
        cursor: json['cursor'] as String? ?? '',
        quotaUsed: json['quotaUsed'] as int? ?? 0,
        quotaLimit: json['quotaLimit'] as int? ?? 0,
      );
}

/// 账号级云端生命周期与当前设备开关（GET /sync/status，只读）。
class SyncCloudStatus {
  final String accountState;
  final bool cloudInitialized;
  final bool currentDeviceEnabled;
  final int enabledDeviceCount;
  final String? vaultId;
  final String? vaultStatus;
  final int quotaUsed;
  final int quotaLimit;

  const SyncCloudStatus({
    required this.accountState,
    required this.cloudInitialized,
    required this.currentDeviceEnabled,
    required this.enabledDeviceCount,
    required this.vaultId,
    required this.vaultStatus,
    required this.quotaUsed,
    required this.quotaLimit,
  });

  factory SyncCloudStatus.fromJson(Map<String, dynamic> json) => SyncCloudStatus(
        accountState: json['accountState'] as String? ?? 'NEVER_ENABLED',
        cloudInitialized: json['cloudInitialized'] as bool? ?? false,
        currentDeviceEnabled: json['currentDeviceEnabled'] as bool? ?? false,
        enabledDeviceCount: json['enabledDeviceCount'] as int? ?? 0,
        vaultId: json['vaultId'] as String?,
        vaultStatus: json['vaultStatus'] as String?,
        quotaUsed: json['quotaUsed'] as int? ?? 0,
        quotaLimit: json['quotaLimit'] as int? ?? 0,
      );
}

/// 首次分析归并统计。
class AnalysisSummary {
  final int localCount;
  final int remoteCount;
  final int localOnly;
  final int remoteOnly;
  final int same;
  final int conflict;
  const AnalysisSummary({
    required this.localCount,
    required this.remoteCount,
    required this.localOnly,
    required this.remoteOnly,
    required this.same,
    required this.conflict,
  });

  factory AnalysisSummary.fromJson(Map<String, dynamic> json) => AnalysisSummary(
        localCount: json['localCount'] as int? ?? 0,
        remoteCount: json['remoteCount'] as int? ?? 0,
        localOnly: json['localOnly'] as int? ?? 0,
        remoteOnly: json['remoteOnly'] as int? ?? 0,
        same: json['same'] as int? ?? 0,
        conflict: json['conflict'] as int? ?? 0,
      );
}

/// 首次分析冲突明细。
class ConflictItem {
  final String path;
  final String localHash;
  final String remoteHash;
  final String conflictType;
  const ConflictItem({
    required this.path,
    required this.localHash,
    required this.remoteHash,
    required this.conflictType,
  });

  factory ConflictItem.fromJson(Map<String, dynamic> json) => ConflictItem(
        path: json['path'] as String? ?? '',
        localHash: json['localHash'] as String? ?? '',
        remoteHash: json['remoteHash'] as String? ?? '',
        conflictType: json['conflictType'] as String? ?? 'CONTENT',
      );
}

/// 首次分析响应（POST /sync/analysis）。
class AnalysisInfo {
  final AnalysisSummary summary;
  final List<ConflictItem> conflicts;
  final String suggestedPath;
  final AnalysisOptions options;
  const AnalysisInfo({
    required this.summary,
    required this.conflicts,
    required this.suggestedPath,
    required this.options,
  });

  factory AnalysisInfo.fromJson(Map<String, dynamic> json) => AnalysisInfo(
        summary: AnalysisSummary.fromJson(
          Map<String, dynamic>.from(json['summary'] as Map? ?? const {}),
        ),
        conflicts: ((json['conflicts'] as List?) ?? const [])
            .map((e) => ConflictItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        suggestedPath: json['suggestedPath'] as String? ?? 'ALREADY_SYNCED',
        options: AnalysisOptions.fromJson(
          Map<String, dynamic>.from(json['options'] as Map? ?? const {}),
        ),
      );
}

class AnalysisOptions {
  final bool upload;
  final bool restore;
  final bool merge;
  const AnalysisOptions({required this.upload, required this.restore, required this.merge});

  factory AnalysisOptions.fromJson(Map<String, dynamic> json) => AnalysisOptions(
        upload: json['upload'] as bool? ?? false,
        restore: json['restore'] as bool? ?? false,
        merge: json['merge'] as bool? ?? false,
      );
}

/// 处理路径类型。
typedef SyncPathKind = String; // 'UPLOAD' | 'RESTORE' | 'MERGE'

// ===== v0.4.1 增量同步闭环（R-145/R-147/R-146 revision 游标模型）=====

/// 单条变更记录（changeset 成员，对应后端 sync_revision）。
class ChangeEntry {
  final int rev;
  final String kind; // 'UPSERT' | 'DELETE' | 'DIR_UPSERT' | 'DIR_DELETE'
  final String objectId;
  final int? versionNo;
  final String path;
  final String? contentHash;
  final int? size;
  final String? sourceDeviceId;
  final String? previousPath;
  const ChangeEntry({
    required this.rev,
    required this.kind,
    required this.objectId,
    required this.versionNo,
    required this.path,
    required this.contentHash,
    required this.size,
    this.sourceDeviceId,
    this.previousPath,
  });

  factory ChangeEntry.fromJson(Map<String, dynamic> json) => ChangeEntry(
        rev: json['rev'] as int? ?? 0,
        kind: json['kind'] as String? ?? 'UPSERT',
        objectId: json['objectId'] as String? ?? '',
        versionNo: json['versionNo'] as int?,
        path: json['path'] as String? ?? '',
        contentHash: json['contentHash'] as String?,
        size: json['size'] as int?,
        sourceDeviceId: json['sourceDeviceId'] as String?,
        previousPath: json['previousPath'] as String?,
      );
}

/// 增量 changeset 响应（GET /sync/changes?cursor=N）。
class ChangesetResponse {
  final int sinceCursor;
  final int nextCursor;
  final int headRev;
  final bool hasMore;
  final List<ChangeEntry> changes;
  const ChangesetResponse({
    required this.sinceCursor,
    required this.nextCursor,
    required this.headRev,
    required this.hasMore,
    required this.changes,
  });

  factory ChangesetResponse.fromJson(Map<String, dynamic> json) => ChangesetResponse(
        sinceCursor: json['sinceCursor'] as int? ?? 0,
        nextCursor: json['nextCursor'] as int? ?? 0,
        headRev: json['headRev'] as int? ?? 0,
        hasMore: json['hasMore'] as bool? ?? false,
        changes: ((json['changes'] as List?) ?? const [])
            .map((e) => ChangeEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// 配额信息（GET /sync/quota，R-146）。
class QuotaInfo {
  final int usedBytes;
  final int limitBytes;
  const QuotaInfo({required this.usedBytes, required this.limitBytes});

  factory QuotaInfo.fromJson(Map<String, dynamic> json) => QuotaInfo(
        usedBytes: json['usedBytes'] as int? ?? 0,
        limitBytes: json['limitBytes'] as int? ?? 0,
      );
}

// ===== v0.4.1 里程碑 2：版本历史与回滚（R-153）+ 冲突（R-148/149/150）=====

/// 版本历史条目（90 天窗口内）。
class VersionEntry {
  final int versionNo;
  final String contentHash;
  final int size;
  final String mediaType;
  final int? parentVersion;
  final String gmtCreate;
  final bool current;
  const VersionEntry({
    required this.versionNo,
    required this.contentHash,
    required this.size,
    required this.mediaType,
    required this.parentVersion,
    required this.gmtCreate,
    this.current = false,
  });

  factory VersionEntry.fromJson(Map<String, dynamic> json) => VersionEntry(
        versionNo: json['versionNo'] as int? ?? 0,
        contentHash: json['contentHash'] as String? ?? '',
        size: json['size'] as int? ?? 0,
        mediaType: json['mediaType'] as String? ?? 'application/octet-stream',
        parentVersion: json['parentVersion'] as int?,
        gmtCreate: json['gmtCreate'] as String? ?? '',
        current: json['current'] as bool? ?? false,
      );
}

/// 版本历史响应（GET /sync/objects/{id}/versions）。
class VersionHistoryResponse {
  final String objectId;
  final int currentVersion;
  final List<VersionEntry> versions;
  const VersionHistoryResponse({
    required this.objectId,
    required this.currentVersion,
    required this.versions,
  });

  factory VersionHistoryResponse.fromJson(Map<String, dynamic> json) => VersionHistoryResponse(
        objectId: json['objectId'] as String? ?? '',
        currentVersion: json['currentVersion'] as int? ?? 0,
        versions: ((json['versions'] as List?) ?? const [])
            .map((e) => VersionEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// 冲突条目（待裁决）。
class ConflictEntry {
  final int id;
  final String path;
  final String conflictType;
  final int? baselineVersion;
  final int? localVersion;
  final int? remoteVersion;
  final String gmtCreate;
  final String objectId;
  final List<String> allowedActions;
  const ConflictEntry({
    required this.id,
    required this.path,
    required this.conflictType,
    required this.baselineVersion,
    required this.localVersion,
    required this.remoteVersion,
    required this.gmtCreate,
    this.objectId = '',
    this.allowedActions = const [],
  });

  factory ConflictEntry.fromJson(Map<String, dynamic> json) => ConflictEntry(
        id: json['id'] as int? ?? 0,
        path: json['path'] as String? ?? '',
        conflictType: json['conflictType'] as String? ?? 'CONTENT',
        baselineVersion: json['baselineVersion'] as int?,
        localVersion: json['localVersion'] as int?,
        remoteVersion: json['remoteVersion'] as int?,
        gmtCreate: json['gmtCreate'] as String? ?? '',
        objectId: json['objectId'] as String? ?? '',
        allowedActions: ((json['allowedActions'] as List?) ?? const []).map((e) => e.toString()).toList(),
      );
}

class ConflictResolutionInfo {
  const ConflictResolutionInfo({required this.conflictId, required this.action,
    required this.objectId, required this.path, this.versionNo, this.contentHash});
  final int conflictId;
  final String action;
  final String objectId;
  final String path;
  final int? versionNo;
  final String? contentHash;

  factory ConflictResolutionInfo.fromJson(Map<String, dynamic> json) => ConflictResolutionInfo(
    conflictId: json['conflictId'] as int? ?? 0,
    action: json['action'] as String? ?? '',
    objectId: json['objectId'] as String? ?? '',
    path: json['path'] as String? ?? '',
    versionNo: json['versionNo'] as int?,
    contentHash: json['contentHash'] as String?,
  );
}

class ManifestFileEntry {
  const ManifestFileEntry({required this.objectId, required this.versionNo, required this.path,
    required this.contentHash, required this.size, required this.mediaType, this.sourceDeviceId, this.updatedAt});
  final String objectId;
  final int versionNo;
  final String path;
  final String contentHash;
  final int size;
  final String mediaType;
  final String? sourceDeviceId;
  /// 云端最后修改时间（后端 sync_file_object.gmt_modified，每次提交新版本更新）
  final DateTime? updatedAt;
  factory ManifestFileEntry.fromJson(Map<String, dynamic> json) => ManifestFileEntry(
    objectId: json['objectId'] as String? ?? '', versionNo: json['versionNo'] as int? ?? 0,
    path: json['path'] as String? ?? '', contentHash: json['contentHash'] as String? ?? '',
    size: json['size'] as int? ?? 0, mediaType: json['mediaType'] as String? ?? 'application/octet-stream',
    sourceDeviceId: json['sourceDeviceId'] as String?,
    updatedAt: json['updatedAt'] != null
        ? DateTime.tryParse(json['updatedAt'].toString())
        : null,
  );
}

class SyncManifest {
  const SyncManifest({required this.headRev, required this.files, required this.directories});
  final int headRev;
  final List<ManifestFileEntry> files;
  final List<String> directories;
  factory SyncManifest.fromJson(Map<String, dynamic> json) => SyncManifest(
    headRev: json['headRev'] as int? ?? 0,
    files: ((json['files'] as List?) ?? const []).map((e) => ManifestFileEntry.fromJson(e as Map<String, dynamic>)).toList(),
    directories: ((json['directories'] as List?) ?? const []).map((e) => e.toString()).toList(),
  );
}

class CommitObjectInfo {
  const CommitObjectInfo({required this.objectId, required this.versionNo, required this.contentHash});
  final String objectId;
  final int versionNo;
  final String contentHash;
  factory CommitObjectInfo.fromJson(Map<String, dynamic> json) => CommitObjectInfo(
    objectId: json['objectId'] as String? ?? '', versionNo: json['versionNo'] as int? ?? 0,
    contentHash: json['contentHash'] as String? ?? '',
  );
}

/// 冲突列表响应（GET /sync/conflicts）。
class ConflictListResponse {
  final List<ConflictEntry> conflicts;
  const ConflictListResponse({required this.conflicts});

  factory ConflictListResponse.fromJson(Map<String, dynamic> json) => ConflictListResponse(
        conflicts: ((json['conflicts'] as List?) ?? const [])
            .map((e) => ConflictEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}
