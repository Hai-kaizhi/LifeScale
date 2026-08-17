//! Production capability error type shared by every 03B2 adapter.
//!
//! This mirrors the 32-entry `CapabilityErrorCode` union in
//! `src/domain/errors.ts`. Every variant serialises to JSON via the same
//! `camelCase` shape that `src/native/TauriVaultPort.ts` validates against
//! `KNOWN_ERROR_CODES`. Adding a new code here REQUIRES adding it to both the
//! TS union and the `KNOWN_ERROR_CODES` set, otherwise the bridge masks it as
//! `vault_init_failed`.

use serde::Serialize;

/// Bridge error: serialises to `{ code, title, message, nextAction, retryable }`.
#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CapabilityError {
    pub code: &'static str,
    pub title: &'static str,
    pub message: &'static str,
    pub next_action: &'static str,
    pub retryable: bool,
}

impl CapabilityError {
    #[allow(clippy::too_many_arguments)]
    pub const fn new(
        code: &'static str,
        title: &'static str,
        message: &'static str,
        next_action: &'static str,
        retryable: bool,
    ) -> Self {
        Self {
            code,
            title,
            message,
            next_action,
            retryable,
        }
    }

    pub const fn selection_expired() -> Self {
        Self::new(
            "vault_selection_expired",
            "所选位置已经失效",
            "本次目录选择已过期或不再可用。",
            "请重新浏览并选择目录。",
            false,
        )
    }

    pub const fn registry_failed() -> Self {
        Self::new(
            "vault_registry_failed",
            "仓库记录保存失败",
            "LifeScale 无法安全保存当前仓库和最近仓库记录。",
            "请检查应用配置目录权限后重试。",
            true,
        )
    }

    pub const fn vault_missing_internal() -> Self {
        Self::new(
            "vault_missing",
            "当前仓库不可用",
            "当前仓库可能已被移动或删除。",
            "请重新选择本地仓库。",
            false,
        )
    }

    pub const fn workspace_load_failed() -> Self {
        Self::new(
            "workspace_load_failed",
            "今日工作态加载失败",
            "LifeScale 暂时无法读取本地草稿。",
            "请重试；如仍失败，请重新启动应用。",
            true,
        )
    }

    pub const fn save_failed() -> Self {
        Self::new(
            "save_failed",
            "草稿保存失败",
            "本次编辑未能写入本地草稿。",
            "请重试；最近一次成功保存的草稿仍然保留。",
            true,
        )
    }

    pub const fn stale_entity() -> Self {
        Self::new(
            "stale_entity",
            "该内容已发生变化",
            "另一处编辑或外部刷新已经更新了这条记录。",
            "请刷新当前状态后重试。",
            false,
        )
    }

    pub const fn card_read_failed() -> Self {
        Self::new(
            "card_read_failed",
            "每日卡片读取失败",
            "LifeScale 暂时无法读取正式每日卡片。",
            "请重试；如仍失败，请检查文件是否被占用。",
            true,
        )
    }

    pub const fn card_structure_missing() -> Self {
        Self::new(
            "card_structure_missing",
            "每日卡片结构异常",
            "正式卡片缺少四段标题中的某一段。",
            "请按四段标题顺序调整后再更新。",
            false,
        )
    }

    pub const fn card_structure_duplicate() -> Self {
        Self::new(
            "card_structure_duplicate",
            "每日卡片存在重复段落",
            "正式卡片里出现了重复的四段标题。",
            "请检查标题，确保每段只出现一次。",
            false,
        )
    }

    pub const fn card_structure_order() -> Self {
        Self::new(
            "card_structure_order",
            "每日本段顺序异常",
            "正式卡片的四段标题顺序与规范不一致。",
            "请按 重点/日程/快速记录/复盘 的顺序调整。",
            false,
        )
    }

    pub const fn card_generate_failed() -> Self {
        Self::new(
            "card_generate_failed",
            "每日卡片生成失败",
            "草稿已保存，但正式每日卡片未能生成。",
            "请重试；草稿不会丢失。",
            true,
        )
    }

    pub const fn card_missing() -> Self {
        Self::new(
            "card_missing",
            "每日卡片已被移动或删除",
            "上次生成的每日卡片不在原位置。",
            "请选择重新生成或定位文件。",
            false,
        )
    }

    pub const fn card_write_denied() -> Self {
        Self::new(
            "card_write_denied",
            "无法写入每日卡片",
            "目标目录没有写入权限或磁盘空间不足。",
            "请检查目录权限或清理磁盘空间后重试。",
            true,
        )
    }

    pub const fn disk_full() -> Self {
        Self::new(
            "disk_full",
            "磁盘空间不足",
            "磁盘没有足够空间写入每日卡片。",
            "请清理磁盘空间后重试。",
            true,
        )
    }

    pub const fn card_verify_failed() -> Self {
        Self::new(
            "card_verify_failed",
            "每日卡片更新结果异常",
            "写入后回读校验失败，文件未被覆盖。",
            "请重试；上一次有效的卡片已保留。",
            true,
        )
    }

    pub const fn storage_recovered() -> Self {
        Self::new(
            "storage_recovered",
            "已从备份恢复本地草稿",
            "本地草稿存储曾损坏，已从最近备份恢复。",
            "请检查最近内容是否完整。",
            false,
        )
    }

    pub const fn storage_unrecoverable() -> Self {
        Self::new(
            "storage_unrecoverable",
            "本地草稿暂时无法恢复",
            "本地草稿存储损坏，且没有可用的备份。",
            "请保留当前文件并联系支持，或重新选择文档库。",
            false,
        )
    }

    pub const fn storage_init_failed() -> Self {
        Self::new(
            "storage_init_failed",
            "正在切换文档库",
            "LifeScale 正在切换文档库，本地草稿需要重新初始化。",
            "请稍候重试。",
            true,
        )
    }

    pub const fn watch_permission_denied() -> Self {
        Self::new(
            "watch_permission_denied",
            "文件变更监听暂不可用",
            "无法监听文档库变化，记录和保存仍可继续。",
            "请检查文档库目录权限。",
            false,
        )
    }

    pub const fn watch_interrupted() -> Self {
        Self::new(
            "watch_interrupted",
            "文件变更监听已中断",
            "文件监听被系统中断，记录和保存仍可继续。",
            "切换或重进文档库可恢复监听。",
            false,
        )
    }

    pub const fn window_start_failed() -> Self {
        Self::new(
            "window_start_failed",
            "应用启动失败",
            "应用主窗口未能正常启动。",
            "请重新启动应用；如仍失败，请重新安装应用。",
            true,
        )
    }

    pub const fn unsupported_platform() -> Self {
        Self::new(
            "unsupported_platform",
            "当前系统版本暂不受支持",
            "LifeScale 需要更新的 Windows 版本。",
            "请升级系统后再使用。",
            false,
        )
    }

    pub const fn missing_resource() -> Self {
        Self::new(
            "missing_resource",
            "应用文件不完整",
            "部分应用资源缺失，应用无法正常运行。",
            "请重新安装应用。",
            false,
        )
    }

    pub const fn corrupt_config() -> Self {
        Self::new(
            "corrupt_config",
            "文档库配置不可用",
            "仓库记录已损坏或不再可用。",
            "请重新选择文件夹。",
            false,
        )
    }

    // -- v0.1.1 capability constructors (knowledge / document / review) -------

    pub const fn knowledge_read_failed() -> Self {
        Self::new(
            "knowledge_read_failed",
            "知识库读取失败",
            "LifeScale 暂时无法读取知识库目录。",
            "请重试；如仍失败，请检查文件是否被占用。",
            true,
        )
    }

    pub const fn knowledge_path_invalid() -> Self {
        Self::new(
            "knowledge_path_invalid",
            "知识库路径不可用",
            "目标路径不在知识库范围内或名称不符合要求。",
            "请检查路径与名称后重试。",
            false,
        )
    }

    pub const fn knowledge_name_conflict() -> Self {
        Self::new(
            "knowledge_name_conflict",
            "存在同名内容",
            "目标位置已经存在同名文件或文件夹。",
            "请更换名称或目标位置后重试。",
            false,
        )
    }

    pub const fn knowledge_write_failed() -> Self {
        Self::new(
            "knowledge_write_failed",
            "知识库写入失败",
            "本次操作未能写入知识库文件。",
            "请重试；如仍失败，请检查目录权限或磁盘空间。",
            true,
        )
    }

    pub const fn knowledge_layout_write_failed() -> Self {
        Self::new(
            "knowledge_layout_write_failed",
            "知识库布局保存失败",
            "显示顺序尚未保存，真实文件位置没有发生变化。",
            "请重试调整显示位置。",
            true,
        )
    }

    pub const fn document_read_failed() -> Self {
        Self::new(
            "document_read_failed",
            "文档读取失败",
            "LifeScale 暂时无法打开这篇文档。",
            "请重试；如仍失败，请检查文件是否被占用或已删除。",
            true,
        )
    }

    pub const fn document_write_failed() -> Self {
        Self::new(
            "document_write_failed",
            "文档保存失败",
            "本次保存未能写入文档，原文件未被覆盖。",
            "请重试；内容已保留，最近一次成功的文档仍然有效。",
            true,
        )
    }

    pub const fn review_source_incomplete() -> Self {
        Self::new(
            "review_source_incomplete",
            "部分正式记录无法读取",
            "范围内的正式卡片存在无法读取的日期，无法生成报告。",
            "请稍后重试，或检查对应日期的文件是否被占用。",
            true,
        )
    }

    pub const fn report_no_records() -> Self {
        Self::new(
            "report_no_records",
            "范围内没有正式记录",
            "所选周期没有任何已生成的正式卡片。",
            "请先生成对应日期的正式卡片后再生成报告。",
            false,
        )
    }

    pub const fn report_write_failed() -> Self {
        Self::new(
            "report_write_failed",
            "报告生成失败",
            "本次报告未能写入磁盘，原报告未被覆盖。",
            "请检查目录权限或磁盘空间后重试。",
            true,
        )
    }

    pub const fn capability_not_ready() -> Self {
        Self::new(
            "capability_not_ready",
            "此能力尚未接入本地文档库",
            "当前版本只在 Mock 演示模式提供这项前端流程，不会用演示数据修改真实文档库。",
            "可使用 v0.1.1 Mock 场景体验，真实文件能力将在联合开发阶段接入。",
            false,
        )
    }

    // -- v0.1.2 search capability constructors (R-023 / R-024) ----------------

    pub const fn search_index_unavailable() -> Self {
        Self::new(
            "search_index_unavailable",
            "搜索索引暂不可用",
            "本地搜索索引暂时无法使用，可在搜索面板中重新建立索引。",
            "请点击“重新建立索引”，或重新打开文档库后重试。",
            false,
        )
    }

    pub const fn search_index_building() -> Self {
        Self::new(
            "search_index_building",
            "正在建立搜索索引",
            "LifeScale 正在为本地文档建立搜索索引，完成后即可搜索。",
            "请稍后再试。",
            false,
        )
    }

    pub const fn search_query_failed() -> Self {
        Self::new(
            "search_query_failed",
            "搜索失败",
            "本次搜索未能完成，索引可能正在更新。",
            "请重试；如仍失败，请重新建立索引。",
            true,
        )
    }

    // -- v0.4.0 sync capability constructors (R-INF-210) ----------------------

    pub const fn sync_engine_failed() -> Self {
        Self::new(
            "sync_engine_failed",
            "同步引擎暂时不可用",
            "本地同步队列读写失败。",
            "请稍后重试，本地记录不受影响。",
            true,
        )
    }
}

/// Result alias used by all production commands.
pub type CommandResult<T> = Result<T, CapabilityError>;
