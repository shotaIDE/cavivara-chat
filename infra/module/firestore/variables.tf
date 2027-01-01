variable "project_id" {
  type        = string
  description = "Google CloudのプロジェクトID"
}

variable "google_project_location" {
  type        = string
  description = "Google Cloudプロジェクトのロケーション"
}

variable "rules_file_path" {
  default     = "../firestore.rules"
  type        = string
  description = "Firestoreルールファイルのパス"
}

variable "enable_delete_protection" {
  default     = false
  type        = bool
  description = "データベースの削除保護を有効にするか否か"
}

variable "enable_backup" {
  default     = false
  type        = bool
  description = "日次バックアップと、過去の時点の状態の読み出しを有効にするか否か"
}

variable "backup_retention_days" {
  default     = 7
  type        = number
  description = "バックアップを保持する日数"

  validation {
    # 日次バックアップの保持期間は、Firestore の仕様上7日までである
    condition     = var.backup_retention_days >= 1 && var.backup_retention_days <= 7
    error_message = "バックアップの保持日数は1日以上7日以下で指定してください。"
  }
}
