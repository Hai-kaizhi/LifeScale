package com.lifescale.backend.sync.service;

import org.junit.jupiter.api.Test;

import java.util.ArrayList;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class SyncHistoryPolicyTest {

    @Test
    void aaBbASequenceArchivesOnlyLastVersionAtEachDeviceSwitch() {
        List<String> archivedSources = new ArrayList<>();
        String currentSource = null;
        for (String next : List.of("A", "A", "B", "B", "A")) {
            if (currentSource != null && SyncHistoryPolicy.shouldArchive(currentSource, next, false)) {
                archivedSources.add(currentSource);
            }
            currentSource = next;
        }

        assertEquals(List.of("A", "B"), archivedSources);
        assertEquals("A", currentSource);
    }

    @Test
    void overwriteAlwaysArchivesRemoteCurrentEvenForSameDevice() {
        assertFalse(SyncHistoryPolicy.shouldArchive("A", "A", false));
        assertTrue(SyncHistoryPolicy.shouldArchive("A", "A", true));
    }
}
