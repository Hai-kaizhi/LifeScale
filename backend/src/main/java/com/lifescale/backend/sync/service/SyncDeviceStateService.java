package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.sync.entity.SyncDeviceState;
import com.lifescale.backend.sync.mapper.SyncDeviceStateMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.List;

/** 维护设备级同步开关；账号级云端数据生命周期仍由 SyncVaultService 负责。 */
@Service
@RequiredArgsConstructor
public class SyncDeviceStateService {
    private final SyncDeviceStateMapper mapper;

    public SyncDeviceState find(Long userId, String deviceId) {
        return mapper.selectOne(new LambdaQueryWrapper<SyncDeviceState>()
                .eq(SyncDeviceState::getUserId, userId)
                .eq(SyncDeviceState::getDeviceId, deviceId));
    }

    public boolean isEnabled(Long userId, String deviceId) {
        SyncDeviceState state = find(userId, deviceId);
        return state != null && Boolean.TRUE.equals(state.getEnabled());
    }

    public long countEnabled(Long userId) {
        return mapper.selectCount(new LambdaQueryWrapper<SyncDeviceState>()
                .eq(SyncDeviceState::getUserId, userId)
                .eq(SyncDeviceState::getEnabled, true));
    }

    public List<SyncDeviceState> findByUserIds(List<Long> userIds) {
        if (userIds == null || userIds.isEmpty()) return List.of();
        return mapper.selectList(new LambdaQueryWrapper<SyncDeviceState>()
                .in(SyncDeviceState::getUserId, userIds));
    }

    public List<SyncDeviceState> findByUserId(Long userId) {
        return mapper.selectList(new LambdaQueryWrapper<SyncDeviceState>()
                .eq(SyncDeviceState::getUserId, userId)
                .orderByDesc(SyncDeviceState::getEnabled)
                .orderByDesc(SyncDeviceState::getLastSeenAt));
    }

    @Transactional(rollbackFor = Exception.class)
    public void enable(Long userId, SyncDeviceService.DeviceContext device) {
        upsert(userId, device, true);
    }

    @Transactional(rollbackFor = Exception.class)
    public void disable(Long userId, SyncDeviceService.DeviceContext device) {
        upsert(userId, device, false);
    }

    @Transactional(rollbackFor = Exception.class)
    public void disableAll(Long userId) {
        List<SyncDeviceState> states = mapper.selectList(new LambdaQueryWrapper<SyncDeviceState>()
                .eq(SyncDeviceState::getUserId, userId)
                .eq(SyncDeviceState::getEnabled, true));
        LocalDateTime now = LocalDateTime.now();
        for (SyncDeviceState state : states) {
            state.setEnabled(false);
            state.setDisabledAt(now);
            state.setLastSeenAt(now);
            mapper.updateById(state);
        }
    }

    private void upsert(Long userId, SyncDeviceService.DeviceContext device, boolean enabled) {
        LocalDateTime now = LocalDateTime.now();
        SyncDeviceState state = find(userId, device.deviceId());
        if (state == null) {
            state = new SyncDeviceState();
            state.setUserId(userId);
            state.setDeviceId(device.deviceId());
            state.setPlatform(device.platform());
            state.setEnabled(enabled);
            state.setEnabledAt(enabled ? now : null);
            state.setDisabledAt(enabled ? null : now);
            state.setLastSeenAt(now);
            try {
                mapper.insert(state);
                return;
            } catch (DuplicateKeyException ignored) {
                state = find(userId, device.deviceId());
            }
        }
        if (state == null) return;
        state.setPlatform(device.platform());
        state.setEnabled(enabled);
        state.setLastSeenAt(now);
        if (enabled) {
            state.setEnabledAt(now);
            state.setDisabledAt(null);
        } else {
            state.setDisabledAt(now);
        }
        mapper.updateById(state);
    }
}
