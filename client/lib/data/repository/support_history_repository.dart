import 'package:house_worker/data/model/support_history.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'support_history_repository.g.dart';

@riverpod
class SupportHistoryRepository extends _$SupportHistoryRepository {
  @override
  Future<List<SupportHistory>> build() {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    return userDatabaseService.getSupportHistories();
  }

  /// 履歴を追加
  Future<void> addHistory(SupportHistory history) async {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    // 現在の履歴を取得
    final currentHistories = await future;

    await userDatabaseService.addSupportHistory(history);

    // 新しい履歴を先頭に追加（最新が先頭）
    final updatedHistories = [history, ...currentHistories];

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(updatedHistories);
  }

  /// 履歴をクリア（デバッグ用）
  Future<void> clear() async {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    await userDatabaseService.clearSupportHistories();

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data([]);
  }
}
