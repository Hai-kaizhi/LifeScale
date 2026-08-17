package com.lifescale.backend.common.response;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 统一响应封装测试（RINF205-2）。
 */
@DisplayName("统一响应 ApiResult")
class ApiResultTest {

    @Test
    @DisplayName("成功响应无 data：code=0、message=成功、data=null")
    void successWithoutData() {
        ApiResult<Void> result = ApiResult.success();

        assertEquals(ResultCode.SUCCESS.getCode(), result.getCode());
        assertEquals(ResultCode.SUCCESS.getMessage(), result.getMessage());
        assertNull(result.getData());
        assertTrue(result.isSuccess());
    }

    @Test
    @DisplayName("成功响应带 data：data 透传")
    void successWithData() {
        ApiResult<String> result = ApiResult.success("payload");

        assertEquals(ResultCode.SUCCESS.getCode(), result.getCode());
        assertEquals("payload", result.getData());
        assertTrue(result.isSuccess());
    }

    @Test
    @DisplayName("失败响应：携带业务错误码与 message")
    void failWithResultCode() {
        ApiResult<Void> result = ApiResult.fail(ResultCode.BETA_CODE_INVALID);

        assertEquals(ResultCode.BETA_CODE_INVALID.getCode(), result.getCode());
        assertEquals(ResultCode.BETA_CODE_INVALID.getMessage(), result.getMessage());
        assertNull(result.getData());
        assertFalse(result.isSuccess());
    }

    @Test
    @DisplayName("失败响应自定义 message：覆盖枚举默认 message")
    void failWithCustomMessage() {
        ApiResult<Void> result = ApiResult.fail(ResultCode.INVALID_PARAM, "邮箱格式不正确");

        assertEquals(ResultCode.INVALID_PARAM.getCode(), result.getCode());
        assertEquals("邮箱格式不正确", result.getMessage());
        assertFalse(result.isSuccess());
    }

    @Test
    @DisplayName("所有业务错误码都有非空 message")
    void allResultCodesHaveMessage() {
        for (ResultCode rc : ResultCode.values()) {
            assertNotNull(rc.getMessage(), "ResultCode " + rc.name() + " 缺少 message");
            assertTrue(rc.getCode() >= 0, "ResultCode " + rc.name() + " code 应非负");
        }
    }

    @Test
    @DisplayName("业务错误码 4xx/5xx 分段正确")
    void resultCodeHttpFamilySegmentation() {
        // 4xxxx 段（客户端错误）
        assertEquals(4, ResultCode.INVALID_PARAM.getCode() / 10000);
        assertEquals(4, ResultCode.UNAUTHORIZED.getCode() / 10000);
        assertEquals(4, ResultCode.EMAIL_ALREADY_REGISTERED.getCode() / 10000);
        // 5xxxx 段（服务端错误）
        assertEquals(5, ResultCode.INTERNAL_ERROR.getCode() / 10000);
        assertEquals(5, ResultCode.SERVICE_UNAVAILABLE.getCode() / 10000);
        // 成功为 0
        assertEquals(0, ResultCode.SUCCESS.getCode());
    }
}
