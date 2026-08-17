package com.lifescale.backend.sync.service;

import com.lifescale.backend.sync.entity.SyncDeviceState;
import com.lifescale.backend.sync.mapper.SyncDeviceStateMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class SyncDeviceStateServiceTest {
    @Mock SyncDeviceStateMapper mapper;

    @Test
    void enableCreatesExactDeviceSetting() {
        SyncDeviceStateService service = new SyncDeviceStateService(mapper);
        when(mapper.selectOne(any())).thenReturn(null);

        service.enable(7L, new SyncDeviceService.DeviceContext("desktop-1", "DESKTOP", "jti-1"));

        ArgumentCaptor<SyncDeviceState> captor = ArgumentCaptor.forClass(SyncDeviceState.class);
        verify(mapper).insert(captor.capture());
        SyncDeviceState state = captor.getValue();
        assertEquals(7L, state.getUserId());
        assertEquals("desktop-1", state.getDeviceId());
        assertEquals("DESKTOP", state.getPlatform());
        assertTrue(state.getEnabled());
        assertNotNull(state.getEnabledAt());
    }

    @Test
    void disableOnlyUpdatesCurrentDevice() {
        SyncDeviceState existing = new SyncDeviceState();
        existing.setId(3L);
        existing.setUserId(7L);
        existing.setDeviceId("desktop-1");
        existing.setEnabled(true);
        SyncDeviceStateService service = new SyncDeviceStateService(mapper);
        when(mapper.selectOne(any())).thenReturn(existing);

        service.disable(7L, new SyncDeviceService.DeviceContext("desktop-1", "DESKTOP", "jti-1"));

        ArgumentCaptor<SyncDeviceState> captor = ArgumentCaptor.forClass(SyncDeviceState.class);
        verify(mapper).updateById(captor.capture());
        assertFalse(captor.getValue().getEnabled());
        assertNotNull(captor.getValue().getDisabledAt());
    }
}
