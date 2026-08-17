package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.NotBlank;
import lombok.Data;

import java.io.Serializable;

/** 云端冲突裁决请求。 */
@Data
public class ResolveConflictRequest implements Serializable {
    /** OVERWRITE / SAVE_AS / KEEP_EDITED / ACCEPT_DELETE / KEEP_BOTH */
    @NotBlank
    private String action;
}
