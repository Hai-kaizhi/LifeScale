package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.NotBlank;
import lombok.Data;

import java.io.Serializable;

/**
 * 建立基线请求（R-144）。
 *
 * 首次同步路径（上传/恢复/合并）完成后，客户端提交一次基线确认，
 * 服务端原子建立基线游标与首次同步状态（R144-7）。
 */
@Data
public class CommitBaselineRequest implements Serializable {

    /** 首次同步采用的处理路径：UPLOAD / RESTORE / MERGE */
    @NotBlank
    private String path;

    /** 本次基线确认的幂等键 */
    @NotBlank
    private String mutationId;
}
