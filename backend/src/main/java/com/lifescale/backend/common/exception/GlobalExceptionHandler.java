package com.lifescale.backend.common.exception;

import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.response.ResultCode;
import jakarta.servlet.http.HttpServletRequest;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.MissingServletRequestParameterException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;

import java.util.stream.Collectors;

/**
 * 全局异常处理（RINF205-3 / G2）。
 *
 * 设计原则（java-springboot 规范 §3）：
 * - 统一兜底，禁止异常堆栈直接回显客户端；
 * - HTTP 状态码语义化映射（业务异常按类型映射 4xx/5xx，禁止全返 200）；
 * - 服务端错误类记录日志并返回脱敏错误体。
 */
@Slf4j
@RestControllerAdvice
public class GlobalExceptionHandler {

    /**
     * 业务异常：按 {@link ResultCode} 语义映射 HTTP 状态码。
     */
    @ExceptionHandler(BusinessException.class)
    public ResponseEntity<ApiResult<Void>> handleBusiness(BusinessException ex, HttpServletRequest request) {
        ResultCode rc = ex.getResultCode();
        HttpStatus status = mapHttpStatus(rc);
        if (status.is5xxServerError()) {
            log.error("业务异常(5xx) method={} uri={} code={}", request.getMethod(), request.getRequestURI(), rc.getCode(), ex);
        } else {
            log.warn("业务异常 method={} uri={} code={} msg={}", request.getMethod(), request.getRequestURI(), rc.getCode(), ex.getMessage());
        }
        return ResponseEntity.status(status).body(ApiResult.fail(rc, ex.getMessage()));
    }

    /**
     * 字段校验失败：返回 400 + 字段级错误明细。
     */
    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ResponseEntity<ApiResult<Void>> handleValidation(MethodArgumentNotValidException ex, HttpServletRequest request) {
        String detail = ex.getBindingResult().getFieldErrors().stream()
                .map(this::formatFieldError)
                .collect(Collectors.joining("; "));
        log.warn("参数校验失败 method={} uri={} detail={}", request.getMethod(), request.getRequestURI(), detail);
        return ResponseEntity.status(HttpStatus.BAD_REQUEST)
                .body(ApiResult.fail(ResultCode.PARAM_FIELD_ERROR, detail));
    }

    /**
     * 缺少必填请求参数：返回 400。
     */
    @ExceptionHandler(MissingServletRequestParameterException.class)
    public ResponseEntity<ApiResult<Void>> handleMissingParam(MissingServletRequestParameterException ex, HttpServletRequest request) {
        log.warn("缺少必填参数 method={} uri={} param={}", request.getMethod(), request.getRequestURI(), ex.getParameterName());
        return ResponseEntity.status(HttpStatus.BAD_REQUEST)
                .body(ApiResult.fail(ResultCode.INVALID_PARAM, "缺少必填参数: " + ex.getParameterName()));
    }

    /**
     * 参数类型不匹配：返回 400。
     */
    @ExceptionHandler(MethodArgumentTypeMismatchException.class)
    public ResponseEntity<ApiResult<Void>> handleTypeMismatch(MethodArgumentTypeMismatchException ex, HttpServletRequest request) {
        log.warn("参数类型不匹配 method={} uri={} param={}", request.getMethod(), request.getRequestURI(), ex.getName());
        return ResponseEntity.status(HttpStatus.BAD_REQUEST)
                .body(ApiResult.fail(ResultCode.INVALID_PARAM, "参数类型不匹配: " + ex.getName()));
    }

    /**
     * 兜底异常：返回 500 脱敏错误体，禁止堆栈回显，记录日志。
     */
    @ExceptionHandler(Exception.class)
    public ResponseEntity<ApiResult<Void>> handleUnexpected(Exception ex, HttpServletRequest request) {
        log.error("未预期异常 method={} uri={}", request.getMethod(), request.getRequestURI(), ex);
        return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR)
                .body(ApiResult.fail(ResultCode.INTERNAL_ERROR));
    }

    /**
     * 按 ResultCode 数值段映射 HTTP 状态码（语义化）。
     * 编码约定：4 位前缀 = HTTP 状态码（如 40101→401、40902→409、50001→500），
     * 即 code / 100 得到 HTTP 状态码。
     */
    private HttpStatus mapHttpStatus(ResultCode rc) {
        int code = rc.getCode();
        if (code == ResultCode.SUCCESS.getCode()) {
            return HttpStatus.OK;
        }
        int httpStatus = code / 100;
        return switch (httpStatus) {
            case 400 -> HttpStatus.BAD_REQUEST;
            case 401 -> HttpStatus.UNAUTHORIZED;
            case 403 -> HttpStatus.FORBIDDEN;
            case 404 -> HttpStatus.NOT_FOUND;
            case 409 -> HttpStatus.CONFLICT;
            case 500 -> HttpStatus.INTERNAL_SERVER_ERROR;
            case 503 -> HttpStatus.SERVICE_UNAVAILABLE;
            default -> HttpStatus.BAD_REQUEST;
        };
    }

    private String formatFieldError(FieldError fe) {
        return fe.getField() + ": " + fe.getDefaultMessage();
    }
}
