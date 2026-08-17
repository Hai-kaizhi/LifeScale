package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;
import java.util.List;

/**
 * 增量 changeset 响应（v0.4.1 新增，R-147 增量拉取）。
 *
 * revision 游标模型：客户端持 sinceCursor 拉取 rev>sinceCursor 的变更列表。
 * 客户端全部应用成功后推进本地游标到 nextCursor（本次返回的最大 rev）。
 *
 * hasMore=true 表示仍有未拉取变更（达 changeset-limit 上限），客户端应继续拉取。
 */
@Data
@Builder
public class ChangesetResponse implements Serializable {

    /** 本次拉取用的起点 rev（客户端上次确认位） */
    private long sinceCursor;

    /** 本次返回的最大 rev；客户端全部应用成功后推进本地游标到此值 */
    private long nextCursor;

    /** 仓库当前最新 rev（供客户端判断是否还有未拉取变更） */
    private long headRev;

    /** 是否还有未拉取变更（达 limit 上限时为 true） */
    private boolean hasMore;

    /** 变更列表（按 rev 升序，客户端按序应用） */
    private List<ChangeEntry> changes;

    @Data
    @Builder
    public static class ChangeEntry implements Serializable {
        /** 变更 rev（仓库级单调递增） */
        private long rev;
        /** 变更类型：UPSERT / DELETE / MOVE / DIR_UPSERT / DIR_DELETE */
        private String kind;
        /** 对象稳定身份（DELETE 时仍携带，供客户端定位本地文件） */
        private String objectId;
        /** 对应服务端版本号（UPSERT 携带，下载正文用；DELETE 为空） */
        private Long versionNo;
        /** 仓库内规范化相对路径 */
        private String path;
        /** 内容指纹 FNV-1a 64-bit（UPSERT 携带，DELETE 为空） */
        private String contentHash;
        /** 内容字节数（UPSERT 携带） */
        private Long size;
        /** 变更来源设备；客户端仅用于回声抑制 */
        private String sourceDeviceId;
        /** MOVE 前路径 */
        private String previousPath;
    }
}
