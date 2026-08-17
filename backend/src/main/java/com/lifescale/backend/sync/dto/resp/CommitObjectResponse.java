package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 提交对象元数据响应（R-INF-209）。
 *
 * 幂等提交：重复 mutationId 返回既有版本与 DUPLICATED 标记，不产生二次副作用（RINF209-4）。
 */
@Data
@Builder
public class CommitObjectResponse implements Serializable {

    /** 对象稳定身份 */
    private String objectId;

    /** 本次提交生成的版本号（重复提交时为既有版本） */
    private long versionNo;

    /** 内容指纹（回传校验） */
    private String contentHash;

    /** 处理结果：APPLIED（首次应用）/ DUPLICATED（幂等命中已有） */
    private String result;
}
