package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/** 移动/重命名后的权威对象位置。 */
@Data
@Builder
public class MoveObjectResponse implements Serializable {
    private String objectId;
    private String previousPath;
    private String path;
    private Long versionNo;
    private String result;
}
