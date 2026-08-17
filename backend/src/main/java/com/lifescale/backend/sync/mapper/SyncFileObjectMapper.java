package com.lifescale.backend.sync.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.sync.entity.SyncFileObject;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

/**
 * 文件对象 Mapper（R-INF-209）。
 */
public interface SyncFileObjectMapper extends BaseMapper<SyncFileObject> {

    /** 绕过 @TableLogic，仅用于通过稳定身份识别 DELETE_EDIT 与恢复已删除对象。 */
    @Select("SELECT * FROM sync_file_object WHERE vault_id = #{vaultId} AND object_id = #{objectId} LIMIT 1")
    SyncFileObject selectIncludingDeletedByObjectId(@Param("vaultId") String vaultId,
                                                     @Param("objectId") String objectId);

    @Update("UPDATE sync_file_object SET normalized_path = #{path}, current_version = #{versionNo}, " +
            "is_deleted = 0, gmt_modified = NOW() " +
            "WHERE vault_id = #{vaultId} AND object_id = #{objectId}")
    int revive(@Param("vaultId") String vaultId, @Param("objectId") String objectId,
               @Param("path") String path, @Param("versionNo") Long versionNo);
}
