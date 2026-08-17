package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 配额信息响应（v0.4.1 新增，R-146 用户配额显示）。
 *
 * 配额只计当前文件内容占用（版本历史与 tombstone 不计）。
 */
@Data
@Builder
public class QuotaResponse implements Serializable {

    /** 已用字节数（只计当前版本） */
    private long usedBytes;

    /** 总配额字节数 */
    private long limitBytes;
}
