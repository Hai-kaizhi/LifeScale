use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum RecordStatus {
    Draft,
    Formalized,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ProjectionStatus {
    Clean,
    Pending,
    Failed,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ScheduleItem {
    pub id: String,
    pub content: String,
    pub time: Value,
    pub category: String,
    #[serde(default = "default_schedule_kind")]
    pub kind: String,
    pub completed: bool,
    pub is_focus: bool,
}

fn default_schedule_kind() -> String {
    "task".to_owned()
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QuickNote {
    pub id: String,
    pub content: String,
    pub created_at: String,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub struct ReviewProgress {
    pub content: String,
    pub completed: bool,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DailyRecord {
    pub id: String,
    pub vault_id: String,
    pub date: String,
    pub schedules: Vec<ScheduleItem>,
    pub quick_notes: Vec<QuickNote>,
    pub review: ReviewProgress,
    pub status: RecordStatus,
    pub formalized_at: Option<String>,
    pub last_saved_at: Option<String>,
    pub revision: i64,
    pub artifact_path: String,
    pub projection_status: ProjectionStatus,
    pub projected_revision: Option<i64>,
    pub projection_error: Option<String>,
    #[serde(default)]
    pub unmanaged_markdown: String,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum DailyRecordOperation {
    UpsertSchedule { schedule: ScheduleItem },
    DeleteSchedule { schedule_id: String },
    UpsertQuickNote { note: QuickNote },
    DeleteQuickNote { note_id: String },
    SetReview { review: ReviewProgress },
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ApplyRecordInput {
    pub vault_id: String,
    pub date: String,
    pub expected_revision: i64,
    pub operations: Vec<DailyRecordOperation>,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct PendingRecord {
    pub vault_id: String,
    pub date: String,
    pub status: String,
    pub last_saved_at: Option<String>,
}

#[derive(Debug, thiserror::Error)]
pub enum CoreError {
    #[error("record is stale")]
    Stale,
    #[error("record is invalid: {0}")]
    Invalid(String),
    #[error("record storage failed: {0}")]
    Storage(String),
}

impl CoreError {
    pub fn code(&self) -> &'static str {
        match self {
            Self::Stale => "stale_entity",
            Self::Invalid(_) => "record_invalid",
            Self::Storage(_) => "record_write_failed",
        }
    }
}
