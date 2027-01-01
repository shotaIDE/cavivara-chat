terraform {
  required_providers {
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "8.12.0"
    }
  }
}

resource "google_firestore_database" "default" {
  project     = var.project_id
  name        = "(default)"
  location_id = var.google_project_location
  type        = "FIRESTORE_NATIVE"

  # ユーザーごとの情報を蓄積しており、失うと復元できない。
  # 本番環境では、誤って削除されないよう保護を有効にする。
  delete_protection_state = var.enable_delete_protection ? "DELETE_PROTECTION_ENABLED" : "DELETE_PROTECTION_DISABLED"
  deletion_policy         = "ABANDON"

  # 誤った書き込みや削除から復旧できるよう、過去の時点の状態を読み出せるようにする。
  point_in_time_recovery_enablement = var.enable_backup ? "POINT_IN_TIME_RECOVERY_ENABLED" : "POINT_IN_TIME_RECOVERY_DISABLED"
}

resource "google_firebaserules_ruleset" "firestore" {
  provider = google-beta
  project  = var.project_id
  source {
    files {
      name    = "firestore.rules"
      content = file(var.rules_file_path)
    }
  }

  depends_on = [
    google_firestore_database.default,
  ]
}

resource "google_firebaserules_release" "firestore" {
  provider     = google-beta
  name         = "cloud.firestore"
  ruleset_name = google_firebaserules_ruleset.firestore.name
  project      = var.project_id

  depends_on = [
    google_firestore_database.default,
  ]
}

# ユーザーごとの情報の日次バックアップ。
#
# 保持期間を過ぎたバックアップは自動で削除される。復元はバックアップからの
# 新しいデータベースの作成という形になるため、復元先の名前は運用時に決める。
resource "google_firestore_backup_schedule" "daily" {
  count = var.enable_backup ? 1 : 0

  project  = var.project_id
  database = google_firestore_database.default.name

  # 保持期間は秒で指定する
  retention = "${var.backup_retention_days * 24 * 60 * 60}s"

  daily_recurrence {}

  depends_on = [
    google_firestore_database.default,
  ]
}
