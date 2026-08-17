package com.lifescale.backend.sync.service;

import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.common.security.AuthenticatedUser;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

/** 从服务端会话解析可信设备身份，绝不采用同步请求体里的自由输入。 */
@Service
@RequiredArgsConstructor
public class SyncDeviceService {
    private final SessionMapper sessionMapper;

    public DeviceContext resolve(AuthenticatedUser user) {
        Session session = user.getJti() == null ? null : sessionMapper.selectByJti(user.getJti());
        String deviceId = session != null ? session.getDeviceId() : user.getDeviceId();
        String platform = session != null ? session.getPlatform() : user.getPlatform();
        if (deviceId == null || deviceId.isBlank()) {
            deviceId = "unknown:" + user.getUserId();
        }
        if (platform == null || platform.isBlank()) {
            platform = "UNKNOWN";
        }
        return new DeviceContext(deviceId, platform, user.getJti());
    }

    public record DeviceContext(String deviceId, String platform, String sessionJti) {}
}
