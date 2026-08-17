package com.lifescale.backend.common.exception;

import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.response.ResultCode;
import jakarta.servlet.http.HttpServletRequest;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;

import java.util.Collections;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * 全局异常处理测试（RINF205-3 / G2）。
 *
 * 覆盖规则：
 * - 业务异常按 ResultCode 语义映射 HTTP 状态码（禁止全返 200）；
 * - 参数校验失败返回 400 + 字段明细；
 * - 兜底异常返回 500 脱敏错误体（不含堆栈）。
 */
@DisplayName("全局异常处理 GlobalExceptionHandler")
class GlobalExceptionHandlerTest {

    private GlobalExceptionHandler handler;

    @BeforeEach
    void setUp() {
        handler = new GlobalExceptionHandler();
    }

    private HttpServletRequest mockRequest() {
        HttpServletRequest req = mock(HttpServletRequest.class);
        when(req.getMethod()).thenReturn("POST");
        when(req.getRequestURI()).thenReturn("/api/test");
        return req;
    }

    @Test
    @DisplayName("BusinessException(EMAIL_ALREADY_REGISTERED) 映射 409")
    void businessExceptionEmailRegisteredMaps409() {
        BusinessException ex = new BusinessException(ResultCode.EMAIL_ALREADY_REGISTERED);
        ResponseEntity<ApiResult<Void>> resp = handler.handleBusiness(ex, mockRequest());

        assertEquals(HttpStatus.CONFLICT, resp.getStatusCode());
        assertEquals(ResultCode.EMAIL_ALREADY_REGISTERED.getCode(), resp.getBody().getCode());
    }

    @Test
    @DisplayName("BusinessException(UNAUTHORIZED) 映射 401")
    void businessExceptionUnauthorizedMaps401() {
        BusinessException ex = new BusinessException(ResultCode.UNAUTHORIZED);
        ResponseEntity<ApiResult<Void>> resp = handler.handleBusiness(ex, mockRequest());

        assertEquals(HttpStatus.UNAUTHORIZED, resp.getStatusCode());
    }

    @Test
    @DisplayName("BusinessException(FORBIDDEN) 映射 403")
    void businessExceptionForbiddenMaps403() {
        BusinessException ex = new BusinessException(ResultCode.FORBIDDEN);
        ResponseEntity<ApiResult<Void>> resp = handler.handleBusiness(ex, mockRequest());

        assertEquals(HttpStatus.FORBIDDEN, resp.getStatusCode());
    }

    @Test
    @DisplayName("BusinessException(INTERNAL_ERROR) 映射 500")
    void businessExceptionInternalErrorMaps500() {
        BusinessException ex = new BusinessException(ResultCode.INTERNAL_ERROR);
        ResponseEntity<ApiResult<Void>> resp = handler.handleBusiness(ex, mockRequest());

        assertEquals(HttpStatus.INTERNAL_SERVER_ERROR, resp.getStatusCode());
    }

    @Test
    @DisplayName("兜底 Exception 返回 500 脱敏错误体（不泄露堆栈）")
    void unexpectedExceptionReturnsSanitized500() {
        Exception ex = new RuntimeException("数据库连接失败(含敏感细节)");
        ResponseEntity<ApiResult<Void>> resp = handler.handleUnexpected(ex, mockRequest());

        assertEquals(HttpStatus.INTERNAL_SERVER_ERROR, resp.getStatusCode());
        assertNotNull(resp.getBody());
        // 返回脱敏的统一 message，而非原始异常信息
        assertEquals(ResultCode.INTERNAL_ERROR.getMessage(), resp.getBody().getMessage());
        assertEquals(ResultCode.INTERNAL_ERROR.getCode(), resp.getBody().getCode());
        assertNull(resp.getBody().getData());
    }

    @Test
    @DisplayName("参数校验失败返回 400 + 字段明细")
    void validationExceptionReturns400WithDetail() throws Exception {
        // 构造 MethodArgumentNotValidException
        org.springframework.validation.BeanPropertyBindingResult bindingResult =
                new org.springframework.validation.BeanPropertyBindingResult(new Object(), "dto");
        bindingResult.addError(new FieldError("dto", "email", "邮箱格式不正确"));

        MethodArgumentNotValidException ex =
                new MethodArgumentNotValidException(null, bindingResult);

        ResponseEntity<ApiResult<Void>> resp = handler.handleValidation(ex, mockRequest());

        assertEquals(HttpStatus.BAD_REQUEST, resp.getStatusCode());
        assertEquals(ResultCode.PARAM_FIELD_ERROR.getCode(), resp.getBody().getCode());
        // message 含字段名
        assertEquals(true, resp.getBody().getMessage().contains("email"));
    }

    @Test
    @DisplayName("参数类型不匹配返回 400")
    void typeMismatchReturns400() {
        MethodArgumentTypeMismatchException ex = mock(MethodArgumentTypeMismatchException.class);
        when(ex.getName()).thenReturn("userId");

        ResponseEntity<ApiResult<Void>> resp = handler.handleTypeMismatch(ex, mockRequest());

        assertEquals(HttpStatus.BAD_REQUEST, resp.getStatusCode());
        assertEquals(ResultCode.INVALID_PARAM.getCode(), resp.getBody().getCode());
    }
}
