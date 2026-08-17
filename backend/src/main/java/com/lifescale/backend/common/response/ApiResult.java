package com.lifescale.backend.common.response;

import com.fasterxml.jackson.annotation.JsonInclude;
import lombok.Getter;

/**
 * 统一响应封装体（RINF205-2 / G1）。
 *
 * 结构：{@code {code, message, data}}。
 * 所有接口返回统一封装体；HTTP 状态码语义化使用，禁止全返 200 再用 body code 区分 HTTP 层。
 *
 * @param <T> data 负载类型
 */
@Getter
@JsonInclude(JsonInclude.Include.NON_NULL)
public class ApiResult<T> {

    private final int code;

    private final String message;

    private final T data;

    private ApiResult(int code, String message, T data) {
        this.code = code;
        this.message = message;
        this.data = data;
    }

    /**
     * 成功响应（无 data）。
     */
    public static ApiResult<Void> success() {
        return new ApiResult<>(ResultCode.SUCCESS.getCode(), ResultCode.SUCCESS.getMessage(), null);
    }

    /**
     * 成功响应（带 data）。
     */
    public static <T> ApiResult<T> success(T data) {
        return new ApiResult<>(ResultCode.SUCCESS.getCode(), ResultCode.SUCCESS.getMessage(), data);
    }

    /**
     * 成功响应（自定义 message）。
     */
    public static <T> ApiResult<T> success(String message, T data) {
        return new ApiResult<>(ResultCode.SUCCESS.getCode(), message, data);
    }

    /**
     * 失败响应（指定结果码）。
     */
    public static <T> ApiResult<T> fail(ResultCode resultCode) {
        return new ApiResult<>(resultCode.getCode(), resultCode.getMessage(), null);
    }

    /**
     * 失败响应（指定结果码 + 自定义 message，覆盖枚举默认 message）。
     */
    public static <T> ApiResult<T> fail(ResultCode resultCode, String message) {
        return new ApiResult<>(resultCode.getCode(), message, null);
    }

    /**
     * 是否成功（便于内部判断）。
     */
    public boolean isSuccess() {
        return this.code == ResultCode.SUCCESS.getCode();
    }
}
