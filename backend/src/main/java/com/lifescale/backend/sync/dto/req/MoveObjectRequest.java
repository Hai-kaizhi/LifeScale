package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.Data;

import java.io.Serializable;

/** 原子移动或重命名一个稳定对象。 */
@Data
public class MoveObjectRequest implements Serializable {
    @NotBlank
    private String mutationId;
    @NotBlank
    private String previousPath;
    @NotBlank
    private String path;
    @NotNull
    @Min(1)
    private Long baseVersion;
}
