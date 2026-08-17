package com.lifescale.backend.common.controller;

import com.lifescale.backend.common.response.ApiResult;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDateTime;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * 服务健康与版本信息接口。
 *
 * 复杂健康指标走 /actuator/health；本接口提供应用层版本探针，供网关/客户端快速探测。
 */
@Tag(name = "通用", description = "健康检查与版本信息")
@RestController
@RequestMapping("/api")
public class HealthController {

    @Operation(summary = "应用版本探针")
    @GetMapping("/ping")
    public ApiResult<Map<String, Object>> ping() {
        Map<String, Object> info = new LinkedHashMap<>();
        info.put("app", "lifescale-backend");
        info.put("version", "0.3.0");
        info.put("serverTime", LocalDateTime.now().toString());
        info.put("status", "UP");
        return ApiResult.success(info);
    }
}
