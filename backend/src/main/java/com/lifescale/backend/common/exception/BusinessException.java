package com.lifescale.backend.common.exception;

import com.lifescale.backend.common.response.ResultCode;
import lombok.Getter;

/**
 * 业务异常基类。
 *
 * 携带 {@link ResultCode}，由 {@link GlobalExceptionHandler} 统一映射为对应 HTTP 状态码 + 业务 code。
 * 业务层抛出业务异常时使用（java-springboot 规范 §3）。
 */
@Getter
public class BusinessException extends RuntimeException {

    private final ResultCode resultCode;

    public BusinessException(ResultCode resultCode) {
        super(resultCode.getMessage());
        this.resultCode = resultCode;
    }

    public BusinessException(ResultCode resultCode, String message) {
        super(message);
        this.resultCode = resultCode;
    }

    public BusinessException(ResultCode resultCode, String message, Throwable cause) {
        super(message, cause);
        this.resultCode = resultCode;
    }
}
