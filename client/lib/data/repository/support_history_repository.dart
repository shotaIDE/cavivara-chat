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

    userDatabaseService.addSupportHistory(history);

    // 新しい履歴を先頭に追加（最新が先頭）
    final updatedHistories = [history, ...currentHistories];

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(updatedHistories);
  }

  /// 履歴をクリア（デバッグ用）
  Future<void> clear() async {
    final currentFuture = future;

    await ref.read(userDatabaseServiceProvider).clearSupportHistories();

    // 読み出しの途中であれば、その完了を待ってから上書きする。待たないと、
    // 後から返ってきた読み出しの結果で、書き込んだ値が消える。
    await currentFuture.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data([]);
  }
}
