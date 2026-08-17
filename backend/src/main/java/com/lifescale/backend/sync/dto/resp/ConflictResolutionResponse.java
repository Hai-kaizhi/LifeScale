package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/** 冲突裁决后的稳定结果。 */
@Data
@Builder
public class ConflictResolutionResponse implements Serializable {
    private Long conflictId;
    private String action;
    private String objectId;
    private String path;
    private Long versionNo;
    private String contentHash;
}
