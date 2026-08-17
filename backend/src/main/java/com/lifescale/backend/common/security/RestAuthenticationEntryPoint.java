package com.lifescale.backend.common.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.response.ResultCode;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.security.core.AuthenticationException;
import org.springframework.security.web.AuthenticationEntryPoint;
import org.springframework.stereotype.Component;

import java.io.IOException;

/**
 * REST 鉴权失败入口（v0.3.1）。
 *
 * 受保护接口在未登录/令牌无效/令牌过期时，Spring Security 抛 AuthenticationException，
 * 由本入口统一返回 401 + {code,message,data}（而非默认 HTML 登录页）。
 */
@Component
@RequiredArgsConstructor
public class RestAuthenticationEntryPoint implements AuthenticationEntryPoint {

    private final ObjectMapper objectMapper;

    @Override
    public void commence(HttpServletRequest request, HttpServletResponse response,
                         AuthenticationException ex) throws IOException {
        ResultCode rc = ResultCode.UNAUTHORIZED;
        response.setStatus(HttpStatus.UNAUTHORIZED.value());
        response.setContentType(MediaType.APPLICATION_JSON_VALUE);
        response.setCharacterEncoding("UTF-8");
        ApiResult<Void> body = ApiResult.fail(rc);
        response.getWriter().write(objectMapper.writeValueAsString(body));
    }
}
