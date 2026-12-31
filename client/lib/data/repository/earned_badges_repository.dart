import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'earned_badges_repository.g.dart';

/// 獲得済みバッジの一覧を永続化するリポジトリ
@riverpod
class EarnedBadgesRepository extends _$EarnedBadgesRepository {
  /// 直近の追加処理。
  ///
  /// Firestore 側はバッジごとに文書を分けており、同時に追加しても失われない。
  /// 一方、画面に出している一覧は、追加前の一覧に足して求めるため、同時に走ると
  /// 片方のバッジが一覧から抜け落ちる。二次元コードの読み取りとイベントの付与の
  /// ように、別々の契機から同時に追加されうるため直列化する。
  Future<void> _lastAdd = Future<void>.value();

  @override
  Future<List<EarnedBadge>> build() {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    return userDatabaseService.getEarnedBadges();
  }

  /// バッジを追加する（最新が先頭）
  ///
  /// 同時に呼び出された場合でも、直前の追加の完了を待ってから実行することで、
  /// いずれのバッジも失われないようにする。
  Future<void> add(EarnedBadge badge) {
    // await をまたいで ref を使うと、その間にこのプロバイダーが破棄されて ref が
    // 無効化される場合がある。そのため、ref への参照は await より前に済ませる。
    final userDatabaseService = ref.read(userDatabaseServiceProvider);
    final currentFuture = future;

    final addFuture = _addAfter(
      _lastAdd,
      badge,
      userDatabaseService: userDatabaseService,
      currentFuture: currentFuture,
    );

    // 追加に失敗しても後続の追加を止めないよう、エラーを握った Future を次の
    // 待ち対象にする。呼び出し元には元の Future を返し、失敗は伝わるようにする。
    _lastAdd = addFuture.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

    return addFuture;
  }

  /// 獲得済みバッジの一覧をリセットする (デバッグ用)
  Future<void> resetForDebug() async {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    await userDatabaseService.clearEarnedBadges();

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(<EarnedBadge>[]);
  }

  Future<void> _addAfter(
    Future<void> previous,
    EarnedBadge badge, {
    required UserDatabaseService userDatabaseService,
    required Future<List<EarnedBadge>> currentFuture,
  }) async {
    await previous;

    final current = ref.mounted ? await future : await currentFuture;

    await userDatabaseService.addEarnedBadge(badge);

    final updated = [badge, ...current];

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(updated);
  }
}
