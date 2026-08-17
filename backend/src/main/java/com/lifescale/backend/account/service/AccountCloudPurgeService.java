package com.lifescale.backend.account.service;

import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.service.SyncVaultService;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Async;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/** 在独立 Spring bean 中执行账号云端清理，确保 {@link Async} 代理真正生效。 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AccountCloudPurgeService {

    private final SyncVaultService vaultService;
    private final SyncObjectStorage objectStorage;
    private final AuditService auditService;

    @Async
    public void purgeAsync(Long userId, String clientIp) {
        SyncVault vault = vaultService.findByUserId(userId);
        if (vault == null) {
            log.info("账号注销：无云端仓库，跳过清除，userId={}", userId);
            return;
        }
        purgeVault(vault, clientIp);
    }

    /** 持久任务兜底：进程重启或即时异步失败后，继续处理 DELETION_PENDING 仓库。 */
    @Scheduled(fixedDelayString = "${lifescale.sync.accountPurgeRetryMs:60000}")
    public void retryPendingPurges() {
        for (SyncVault vault : vaultService.findDeletionPending(50)) {
            purgeVault(vault, null);
        }
    }

    private void purgeVault(SyncVault vault, String clientIp) {
        Long userId = vault.getUserId();
        try {
            vaultService.clearVaultData(vault, objectStorage);
            auditService.record(AuditEventType.SYNC_CLEAR, userId, null, clientIp, true,
                    "account-deletion cloud purged, vaultId=" + vault.getVaultId());
            log.info("账号注销：云端数据已清除，userId={}, vaultId={}", userId, vault.getVaultId());
        } catch (Exception e) {
            log.warn("账号注销：云端数据清除失败，保留任务等待重试，userId={}, err={}",
                    userId, e.getMessage());
            auditService.record(AuditEventType.SYNC_CLEAR, userId, null, clientIp, false,
                    "account-deletion purge failed, will retry: " + e.getMessage());
        }
    }
}
