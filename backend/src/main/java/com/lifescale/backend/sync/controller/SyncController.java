package com.lifescale.backend.sync.controller;

import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.security.AuthenticatedUser;
import com.lifescale.backend.common.util.IpUtils;
import com.lifescale.backend.sync.dto.req.CommitBaselineRequest;
import com.lifescale.backend.sync.dto.req.CommitObjectRequest;
import com.lifescale.backend.sync.dto.req.DeleteObjectRequest;
import com.lifescale.backend.sync.dto.req.DirEntryRequest;
import com.lifescale.backend.sync.dto.req.DisableSyncRequest;
import com.lifescale.backend.sync.dto.req.MoveObjectRequest;
import com.lifescale.backend.sync.dto.req.RollbackRequest;
import com.lifescale.backend.sync.dto.req.ResolveConflictRequest;
import com.lifescale.backend.sync.dto.req.SyncAnalysisRequest;
import com.lifescale.backend.sync.dto.req.UploadUrlRequest;
import com.lifescale.backend.sync.dto.resp.AckResponse;
import com.lifescale.backend.sync.dto.resp.AnalysisResponse;
import com.lifescale.backend.sync.dto.resp.ChangesetResponse;
import com.lifescale.backend.sync.dto.resp.CommitObjectResponse;
import com.lifescale.backend.sync.dto.resp.ConflictResponse;
import com.lifescale.backend.sync.dto.resp.ConflictResolutionResponse;
import com.lifescale.backend.sync.dto.resp.DisableSyncResponse;
import com.lifescale.backend.sync.dto.resp.PresignedUrlResponse;
import com.lifescale.backend.sync.dto.resp.ManifestResponse;
import com.lifescale.backend.sync.dto.resp.MoveObjectResponse;
import com.lifescale.backend.sync.dto.resp.QuotaResponse;
import com.lifescale.backend.sync.dto.resp.SyncStatusResponse;
import com.lifescale.backend.sync.dto.resp.VaultResponse;
import com.lifescale.backend.sync.dto.resp.VersionHistoryResponse;
import com.lifescale.backend.sync.entity.SyncDir;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.service.SyncAnalysisService;
import com.lifescale.backend.sync.service.SyncChangeService;
import com.lifescale.backend.sync.service.SyncConflictService;
import com.lifescale.backend.sync.service.SyncDirService;
import com.lifescale.backend.sync.service.SyncDeviceService;
import com.lifescale.backend.sync.service.SyncDeviceStateService;
import com.lifescale.backend.sync.service.SyncManifestService;
import com.lifescale.backend.sync.service.SyncObjectService;
import com.lifescale.backend.sync.service.SyncVaultService;
import com.lifescale.backend.sync.service.SyncVersionService;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Min;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.core.io.InputStreamResource;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.io.InputStream;
import java.util.List;

/**
 * 云同步 Controller（R-INF-209 / R-144）。
 *
 * 分层职责（java-springboot 规范 §分层）：Controller 只做参数校验与转发，
 * 业务逻辑全部下沉 Service。所有端点需 USER 角色（SecurityConfig 登记或 anyRequest 兜底）。
 *
 * 接口契约（前后端一致）：
 * - GET  /sync/vault                          获取/初始化仓库
 * - POST /sync/analysis                       首次分析
 * - POST /sync/objects/upload-url             签发上传授权
 * - POST /sync/objects                        提交对象元数据（幂等）
 * - GET  /sync/objects/{objectId}/download-url?versionNo=  签发下载授权
 * - POST /sync/commit-baseline                建立基线
 * - POST /sync/disable                        关闭云同步（可选清除云端）
 */
@Slf4j
@RestController
@RequestMapping("/sync")
@RequiredArgsConstructor
@Tag(name = "云同步域", description = "全仓库云同步：首次分析与对象存取")
public class SyncController {

    private final SyncVaultService vaultService;
    private final SyncAnalysisService analysisService;
    private final SyncObjectService objectService;
    private final SyncChangeService changeService;
    private final SyncVersionService versionService;
    private final SyncConflictService conflictService;
    private final SyncDirService dirService;
    private final SyncDeviceService deviceService;
    private final SyncDeviceStateService deviceStateService;
    private final SyncManifestService manifestService;
    private final SyncObjectStorage objectStorage;
    private final AuditService auditService;

    @Operation(summary = "获取或初始化云端仓库")
    @GetMapping("/vault")
    public ApiResult<VaultResponse> getVault(@AuthenticationPrincipal AuthenticatedUser user) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        return ApiResult.success(vaultService.toResponse(vault));
    }

    @Operation(summary = "查询账号云端状态与当前设备同步开关（只读，不创建仓库）")
    @GetMapping("/status")
    public ApiResult<SyncStatusResponse> getStatus(@AuthenticationPrincipal AuthenticatedUser user) {
        SyncVault vault = vaultService.findByUserId(user.getUserId());
        var device = deviceService.resolve(user);
        return ApiResult.success(SyncStatusResponse.builder()
                .accountState(vaultService.accountState(vault))
                .cloudInitialized(vaultService.cloudInitialized(vault))
                .currentDeviceEnabled(deviceStateService.isEnabled(user.getUserId(), device.deviceId()))
                .enabledDeviceCount(deviceStateService.countEnabled(user.getUserId()))
                .vaultId(vault == null ? null : vault.getVaultId())
                .vaultStatus(vault == null ? null : vault.getStatus())
                .quotaUsed(vault == null || vault.getQuotaUsed() == null ? 0L : vault.getQuotaUsed())
                .quotaLimit(vaultService.effectiveQuotaLimitOrDefault(vault))
                .build());
    }

    @Operation(summary = "获取仓库当前态 manifest（恢复、合并与基线修复）")
    @GetMapping("/manifest")
    public ApiResult<ManifestResponse> getManifest(@AuthenticationPrincipal AuthenticatedUser user) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        return ApiResult.success(manifestService.build(vault.getVaultId()));
    }

    @Operation(summary = "首次分析：归并本地与云端，返回三选项建议")
    @PostMapping("/analysis")
    public ApiResult<AnalysisResponse> analyze(
            @AuthenticationPrincipal AuthenticatedUser user,
            @Valid @RequestBody SyncAnalysisRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        AnalysisResponse response = analysisService.analyze(vault.getVaultId(), request);
        auditService.record(AuditEventType.SYNC_ANALYSIS, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "path=" + response.getSuggestedPath() + " conflicts=" + response.getSummary().getConflict());
        return ApiResult.success(response);
    }

    @Operation(summary = "签发对象上传授权 URL")
    @PostMapping("/objects/upload-url")
    public ApiResult<PresignedUrlResponse> presignUpload(
            @AuthenticationPrincipal AuthenticatedUser user,
            @Valid @RequestBody UploadUrlRequest request) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        return ApiResult.success(objectService.presignUpload(vault, request));
    }

    @Operation(summary = "提交对象元数据（幂等，建立版本）")
    @PostMapping("/objects")
    public ApiResult<CommitObjectResponse> commitObject(
            @AuthenticationPrincipal AuthenticatedUser user,
            @Valid @RequestBody CommitObjectRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var device = deviceService.resolve(user);
        CommitObjectResponse response = objectService.commitObject(vault, request, device.sessionJti(),
                device.deviceId(), device.platform());
        auditService.record(AuditEventType.SYNC_UPLOAD, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "objectId=" + response.getObjectId() + " version=" + response.getVersionNo()
                        + " result=" + response.getResult());
        return ApiResult.success(response);
    }

    @Operation(summary = "签发对象下载授权 URL")
    @GetMapping("/objects/{objectId}/download-url")
    public ApiResult<PresignedUrlResponse> presignDownload(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable String objectId,
            @RequestParam(value = "versionNo", required = false) @Min(0) Long versionNo) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        long v = versionNo == null ? 1L : versionNo;
        return ApiResult.success(objectService.presignDownload(vault.getVaultId(), objectId, v));
    }

    @Operation(summary = "建立首次同步基线")
    @PostMapping("/commit-baseline")
    public ApiResult<Void> commitBaseline(
            @AuthenticationPrincipal AuthenticatedUser user,
            @Valid @RequestBody CommitBaselineRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        objectService.commitBaseline(vault, request.getPath(), request.getMutationId(), user.getJti());
        deviceStateService.enable(user.getUserId(), deviceService.resolve(user));
        AuditEventType type = "RESTORE".equals(request.getPath())
                ? AuditEventType.SYNC_RESTORE
                : AuditEventType.SYNC_VAULT_INIT;
        auditService.record(type, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true, "path=" + request.getPath());
        return ApiResult.success();
    }

    @Operation(summary = "流式中转上传对象正文并提交版本（本地存储模式用）")
    @PostMapping("/objects/{objectId}/content")
    public ApiResult<CommitObjectResponse> putObjectContent(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable String objectId,
            @RequestParam String path,
            @RequestParam String contentHash,
            @RequestParam(required = false) Long size,
            @RequestParam(required = false) String mediaType,
            @RequestParam String mutationId,
            @RequestParam(defaultValue = "UPLOAD") String operation,
            @RequestParam(defaultValue = "0") @Min(0) Long baseVersion,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        CommitObjectRequest req = new CommitObjectRequest();
        req.setObjectId(objectId);
        req.setPath(path);
        req.setContentHash(contentHash);
        req.setSize(size);
        req.setMediaType(mediaType);
        req.setMutationId(mutationId);
        req.setOperation(operation);
        req.setBaseVersion(baseVersion);
        try (InputStream in = httpRequest.getInputStream()) {
            var device = deviceService.resolve(user);
            CommitObjectResponse response = objectService.putAndCommit(vault, req, in,
                    device.sessionJti(), device.deviceId(), device.platform());
            auditService.record(AuditEventType.SYNC_UPLOAD, user.getUserId(), null,
                    IpUtils.getClientIp(httpRequest), true,
                    "objectId=" + response.getObjectId() + " version=" + response.getVersionNo()
                            + " result=" + response.getResult());
            return ApiResult.success(response);
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            log.warn("sync 流式上传失败: vaultId={}, objectId={}, err={}", vault.getVaultId(), objectId, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    @Operation(summary = "流式中转下载对象正文（本地存储模式用）")
    @GetMapping("/objects/{objectId}/content")
    public ResponseEntity<InputStreamResource> getObjectContent(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable String objectId,
            @RequestParam(required = false) @Min(0) Long versionNo) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        long v = versionNo == null ? objectService.currentVersionNo(vault.getVaultId(), objectId) : versionNo;
        InputStream in = objectService.openContent(vault.getVaultId(), objectId, v);
        long len = objectService.contentLength(vault.getVaultId(), objectId, v);
        HttpHeaders headers = new HttpHeaders();
        headers.setContentType(MediaType.APPLICATION_OCTET_STREAM);
        if (len > 0) {
            headers.setContentLength(len);
        }
        return ResponseEntity.ok().headers(headers).body(new InputStreamResource(in));
    }

    @Operation(summary = "拉取增量 changeset（revision 游标模型）")
    @GetMapping("/changes")
    public ApiResult<ChangesetResponse> getChanges(
            @AuthenticationPrincipal AuthenticatedUser user,
            @RequestParam(defaultValue = "0") @Min(0) long cursor) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var revisions = changeService.listChanges(vault.getVaultId(), cursor);
        var entries = revisions.stream()
                .map(r -> ChangesetResponse.ChangeEntry.builder()
                        .rev(r.getRev())
                        .kind(r.getKind())
                        .objectId(r.getObjectId())
                        .versionNo(r.getVersionNo())
                        .path(r.getPath())
                        .contentHash(r.getContentHash())
                        .size(r.getSize())
                        .sourceDeviceId(r.getSourceDeviceId())
                        .previousPath(r.getPreviousPath())
                        .build())
                .toList();
        long nextCursor = revisions.isEmpty() ? cursor : revisions.get(revisions.size() - 1).getRev();
        long head = changeService.headRev(vault.getVaultId());
        return ApiResult.success(ChangesetResponse.builder()
                .sinceCursor(cursor)
                .nextCursor(nextCursor)
                .headRev(head)
                .hasMore(nextCursor < head)
                .changes(entries)
                .build());
    }

    @Operation(summary = "确认游标（客户端已应用 changeset 到该 rev）")
    @PostMapping("/ack")
    public ApiResult<AckResponse> ack(
            @AuthenticationPrincipal AuthenticatedUser user,
            @RequestParam @Min(0) long cursor) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        changeService.advanceServerCursor(vault, cursor);
        return ApiResult.success(AckResponse.builder().acknowledgedRev(cursor).build());
    }

    @Operation(summary = "删除对象（tombstone + DELETE revision）")
    @DeleteMapping("/objects/{objectId}")
    public ApiResult<Void> deleteObject(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable String objectId,
            @Valid @RequestBody DeleteObjectRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var device = deviceService.resolve(user);
        objectService.deleteObject(vault, request, device.sessionJti(), device.deviceId());
        auditService.record(AuditEventType.SYNC_CLEAR, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "delete path=" + request.getPath() + " objectId=" + objectId);
        return ApiResult.success();
    }

    @Operation(summary = "移动或重命名稳定对象（目标占用时生成 PATH 冲突）")
    @PatchMapping("/objects/{objectId}/path")
    public ApiResult<MoveObjectResponse> moveObject(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable String objectId,
            @Valid @RequestBody MoveObjectRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var device = deviceService.resolve(user);
        MoveObjectResponse response = objectService.moveObject(vault, objectId, request,
                device.sessionJti(), device.deviceId(), device.platform());
        auditService.record(AuditEventType.SYNC_UPLOAD, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "move objectId=" + objectId + " from=" + request.getPreviousPath() + " to=" + response.getPath());
        return ApiResult.success(response);
    }

    // ===== V9 空目录同步（移动端与桌面端知识库完全同步）=====

    @Operation(summary = "记录空目录条目（UPSERT，DIR revision）")
    @PutMapping("/dirs")
    public ApiResult<Void> upsertDir(
            @AuthenticationPrincipal AuthenticatedUser user,
            @Valid @RequestBody DirEntryRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        dirService.recordDir(vault, request.getPath());
        auditService.record(AuditEventType.SYNC_UPLOAD, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "dir=" + request.getPath());
        return ApiResult.success();
    }

    @Operation(summary = "标记空目录条目删除（DIR_DELETE revision）")
    @DeleteMapping("/dirs")
    public ApiResult<Void> deleteDir(
            @AuthenticationPrincipal AuthenticatedUser user,
            @Valid @RequestBody DirEntryRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        dirService.removeDir(vault, request.getPath());
        auditService.record(AuditEventType.SYNC_CLEAR, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "delete dir=" + request.getPath());
        return ApiResult.success();
    }

    @Operation(summary = "查询全部活跃空目录清单（启动补齐用，V9）")
    @GetMapping("/dirs")
    public ApiResult<List<String>> listDirs(@AuthenticationPrincipal AuthenticatedUser user) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        return ApiResult.success(dirService.listActiveDirs(vault.getVaultId()).stream()
                .map(SyncDir::getPath)
                .toList());
    }

    @Operation(summary = "查询当前账号配额")
    @GetMapping("/quota")
    public ApiResult<QuotaResponse> getQuota(@AuthenticationPrincipal AuthenticatedUser user) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        return ApiResult.success(QuotaResponse.builder()
                .usedBytes(vault.getQuotaUsed() == null ? 0L : vault.getQuotaUsed())
                .limitBytes(vaultService.effectiveQuotaLimit(vault))
                .build());
    }

    // ===== 里程碑 2：版本历史与回滚（R-153）+ 冲突处理（R-148/149/150）=====

    @Operation(summary = "查询文件当前版本与最近 90 天跨设备历史")
    @GetMapping("/objects/{objectId}/versions")
    public ApiResult<VersionHistoryResponse> listVersions(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable String objectId) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var versions = versionService.listVersions(vault.getVaultId(), objectId);
        var entries = versions.stream()
                .map(v -> VersionHistoryResponse.VersionEntry.builder()
                        .versionNo(v.getVersionNo())
                        .contentHash(v.getContentHash())
                        .size(v.getSize() == null ? 0 : v.getSize())
                        .mediaType(v.getMediaType())
                        .parentVersion(v.getParentVersion())
                        .gmtCreate(v.getGmtCreate())
                        .current(v.getVersionNo() != null && v.getVersionNo() == objectService.currentVersionNo(
                                vault.getVaultId(), objectId))
                        .build())
                .toList();
        long current = objectService.currentVersionNo(vault.getVaultId(), objectId);
        return ApiResult.success(VersionHistoryResponse.builder()
                .objectId(objectId)
                .currentVersion(current)
                .versions(entries)
                .build());
    }

    @Operation(summary = "快照式回滚到历史版本（历史不可改写）")
    @PostMapping("/objects/{objectId}/rollback")
    public ApiResult<VersionHistoryResponse.VersionEntry> rollback(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable String objectId,
            @Valid @RequestBody RollbackRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var device = deviceService.resolve(user);
        SyncFileVersion rolled = versionService.rollback(vault, objectId, request.getTargetVersionNo(),
                request.getMutationId(), device.sessionJti(), device.deviceId(), device.platform());
        auditService.record(AuditEventType.SYNC_UPLOAD, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "rollback objectId=" + objectId + " target=" + request.getTargetVersionNo()
                        + " newVersion=" + rolled.getVersionNo());
        return ApiResult.success(VersionHistoryResponse.VersionEntry.builder()
                .versionNo(rolled.getVersionNo())
                .contentHash(rolled.getContentHash())
                .size(rolled.getSize() == null ? 0 : rolled.getSize())
                .mediaType(rolled.getMediaType())
                .parentVersion(rolled.getParentVersion())
                .gmtCreate(rolled.getGmtCreate())
                .current(true)
                .build());
    }

    @Operation(summary = "列出待裁决冲突")
    @GetMapping("/conflicts")
    public ApiResult<ConflictResponse> listConflicts(@AuthenticationPrincipal AuthenticatedUser user) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var conflicts = conflictService.listPendingConflicts(vault.getVaultId());
        var entries = conflicts.stream()
                .map(c -> ConflictResponse.ConflictEntry.builder()
                        .id(c.getId())
                        .path(c.getPath())
                        .conflictType(c.getConflictType())
                        .baselineVersion(c.getBaselineVersion())
                        .localVersion(c.getLocalVersion())
                        .remoteVersion(c.getRemoteVersion())
                        .objectId(c.getObjectId())
                        .allowedActions(allowedConflictActions(c.getConflictType()))
                        .gmtCreate(c.getGmtCreate())
                        .build())
                .toList();
        return ApiResult.success(ConflictResponse.builder().conflicts(entries).build());
    }

    @Operation(summary = "原子裁决冲突（覆盖、另存、保留编辑或接受删除）")
    @PostMapping("/conflicts/{conflictId}/resolve")
    public ApiResult<ConflictResolutionResponse> resolveConflict(
            @AuthenticationPrincipal AuthenticatedUser user,
            @PathVariable Long conflictId,
            @Valid @RequestBody ResolveConflictRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var device = deviceService.resolve(user);
        ConflictResolutionResponse response = objectService.resolveConflict(vault, conflictId,
                request.getAction(), device.sessionJti(), device.deviceId(), device.platform());
        auditService.record(AuditEventType.SYNC_CLEAR, user.getUserId(), null,
                IpUtils.getClientIp(httpRequest), true,
                "resolveConflict id=" + conflictId);
        return ApiResult.success(response);
    }

    @Operation(summary = "关闭云同步（可选清除云端数据）")
    @PostMapping("/disable")
    public ApiResult<DisableSyncResponse> disableSync(
            @AuthenticationPrincipal AuthenticatedUser user,
            @Valid @RequestBody DisableSyncRequest request,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.getOrCreateVault(user.getUserId());
        var device = deviceService.resolve(user);
        boolean clearCloud = Boolean.TRUE.equals(request.getClearCloud());
        String status;
        if (clearCloud) {
            vaultService.clearVaultData(vault, objectStorage);
            deviceStateService.disableAll(user.getUserId());
            status = vault.getStatus();
            auditService.record(AuditEventType.SYNC_CLEAR, user.getUserId(), null,
                    IpUtils.getClientIp(httpRequest), true, "vaultId=" + vault.getVaultId());
        } else {
            // 关闭只作用于当前设备。账号云端仓库和其他设备继续保持原状态。
            deviceStateService.disable(user.getUserId(), device);
            status = "DEVICE_DISABLED";
            auditService.record(AuditEventType.SYNC_PAUSE, user.getUserId(), null,
                    IpUtils.getClientIp(httpRequest), true, "vaultId=" + vault.getVaultId());
        }
        return ApiResult.success(DisableSyncResponse.builder()
                .status(status)
                .cleared(clearCloud)
                .build());
    }

    private List<String> allowedConflictActions(String conflictType) {
        if (SyncConflictService.TYPE_DELETE_EDIT.equals(conflictType)) {
            return List.of("KEEP_EDITED", "ACCEPT_DELETE");
        }
        if (SyncConflictService.TYPE_PATH.equals(conflictType)) {
            return List.of("SAVE_AS");
        }
        return List.of("OVERWRITE", "SAVE_AS");
    }
}
