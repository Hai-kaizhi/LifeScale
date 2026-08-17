package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 游标确认响应（v0.4.1 新增，R-147 增量拉取）。
 *
 * 客户端应用 changeset 成功后回传确认位，服务端记录最新确认的 rev（观测/恢复辅助）。
 */
@Data
@Builder
public class AckResponse implements Serializable {
    /** 服务端记录的确认位 */
    private long acknowledgedRev;
}
