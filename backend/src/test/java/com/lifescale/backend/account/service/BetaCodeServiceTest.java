package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.entity.BetaCode;
import com.lifescale.backend.account.mapper.BetaCodeMapper;
import com.lifescale.backend.account.mapper.BetaCodeUseMapper;
import com.lifescale.backend.account.util.BetaCodeHasher;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 内测码服务测试（R-131）。
 *
 * 覆盖规则：
 * - R131-1：校验有效性四条件（存在/未停用/未过期/未用尽）；
 * - R131-2：无效码无副作用；
 * - R131-3/4：原子占用 + 并发单胜者。
 */
@DisplayName("内测码服务 BetaCodeService")
@ExtendWith(MockitoExtension.class)
class BetaCodeServiceTest {

    @Mock
    private BetaCodeMapper betaCodeMapper;

    @Mock
    private BetaCodeUseMapper betaCodeUseMapper;

    @InjectMocks
    private BetaCodeService betaCodeService;

    private BetaCode availableCode() {
        BetaCode code = new BetaCode();
        code.setId(1L);
        code.setCodeHash(BetaCodeHasher.hash("VALIDCODE01"));
        code.setStatus("AVAILABLE");
        code.setMaxUses(10);
        code.setUsedCount(0);
        code.setGmtExpire(null);
        return code;
    }

    @Test
    @DisplayName("R131-1：有效码（AVAILABLE + 未用尽 + 未过期）校验通过")
    void validateValidCode() {
        when(betaCodeMapper.selectOne(any(QueryWrapper.class))).thenReturn(availableCode());

        BetaCode result = betaCodeService.validate("VALIDCODE01");

        assertNotNull(result);
        assertEquals(1L, result.getId());
    }

    @Test
    @DisplayName("R131-1：码不存在返回 null（统一无效）")
    void validateNonExistentReturnsNull() {
        when(betaCodeMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);

        assertNull(betaCodeService.validate("NOTEXIST123"));
    }

    @Test
    @DisplayName("R131-1：已停用码返回 null")
    void validateDisabledReturnsNull() {
        BetaCode disabled = availableCode();
        disabled.setStatus("DISABLED");
        when(betaCodeMapper.selectOne(any(QueryWrapper.class))).thenReturn(disabled);

        assertNull(betaCodeService.validate("VALIDCODE01"));
    }

    @Test
    @DisplayName("R131-1：已过期码返回 null")
    void validateExpiredReturnsNull() {
        BetaCode expired = availableCode();
        expired.setGmtExpire(LocalDateTime.now().minusDays(1));
        when(betaCodeMapper.selectOne(any(QueryWrapper.class))).thenReturn(expired);

        assertNull(betaCodeService.validate("VALIDCODE01"));
    }

    @Test
    @DisplayName("R131-1：已用尽码返回 null（usedCount >= maxUses）")
    void validateExhaustedReturnsNull() {
        BetaCode exhausted = availableCode();
        exhausted.setUsedCount(10);
        exhausted.setMaxUses(10);
        when(betaCodeMapper.selectOne(any(QueryWrapper.class))).thenReturn(exhausted);

        assertNull(betaCodeService.validate("VALIDCODE01"));
    }

    @Test
    @DisplayName("R131-1：空/null 明文返回 null")
    void validateBlankReturnsNull() {
        assertNull(betaCodeService.validate(null));
        assertNull(betaCodeService.validate(""));
        assertNull(betaCodeService.validate("   "));
    }

    @Test
    @DisplayName("R131-3：占用成功（incrementUsedCount=1 + 写占用记录）")
    void consumeSuccess() {
        BetaCode code = availableCode();
        when(betaCodeMapper.incrementUsedCount(1L)).thenReturn(1);
        when(betaCodeUseMapper.insert(any(com.lifescale.backend.account.entity.BetaCodeUse.class))).thenReturn(1);

        betaCodeService.consume(code, 100L, "127.0.0.1");

        ArgumentCaptor<com.lifescale.backend.account.entity.BetaCodeUse> captor =
                ArgumentCaptor.forClass(com.lifescale.backend.account.entity.BetaCodeUse.class);
        verify(betaCodeUseMapper).insert(captor.capture());
        assertEquals(1L, captor.getValue().getBetaCodeId());
        assertEquals(100L, captor.getValue().getUserId());
        assertEquals("127.0.0.1", captor.getValue().getClientIp());
    }

    @Test
    @DisplayName("R131-4：并发占用失败（incrementUsedCount=0）抛 BETA_CODE_INVALID，不写占用记录")
    void consumeConcurrentFailure() {
        BetaCode code = availableCode();
        when(betaCodeMapper.incrementUsedCount(1L)).thenReturn(0);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> betaCodeService.consume(code, 100L, "127.0.0.1"));

        assertEquals(ResultCode.BETA_CODE_INVALID, ex.getResultCode());
        verify(betaCodeUseMapper, org.mockito.Mockito.never()).insert(any(com.lifescale.backend.account.entity.BetaCodeUse.class));
    }

    @Test
    @DisplayName("R131-7：占用记录写入唯一键冲突（重复占用）抛 BETA_CODE_INVALID")
    void consumeDuplicateThrows() {
        BetaCode code = availableCode();
        when(betaCodeMapper.incrementUsedCount(1L)).thenReturn(1);
        when(betaCodeUseMapper.insert(any(com.lifescale.backend.account.entity.BetaCodeUse.class))).thenThrow(new RuntimeException("Duplicate entry 'uk_beta_code_user'"));

        BusinessException ex = assertThrows(BusinessException.class,
                () -> betaCodeService.consume(code, 100L, "127.0.0.1"));
        assertEquals(ResultCode.BETA_CODE_INVALID, ex.getResultCode());
    }

    @Test
    @DisplayName("createBetaCode：创建成功，状态 AVAILABLE，明文回填到 remark")
    void createBetaCodeSuccess() {
        when(betaCodeMapper.insert(any(com.lifescale.backend.account.entity.BetaCode.class))).thenReturn(1);

        BetaCode created = betaCodeService.createBetaCode(5, null, "admin", "测试");

        assertNotNull(created);
        assertEquals("AVAILABLE", created.getStatus());
        assertEquals(5, created.getMaxUses());
        assertEquals(0, created.getUsedCount());
        assertNotNull(created.getCodeHash());
        assertNotNull(created.getRemark(), "明文应回填到 remark 便于 dev 打印");
        // 哈希值与明文 remark 对应
        assertEquals(created.getCodeHash(), BetaCodeHasher.hash(created.getRemark()));
    }
}
