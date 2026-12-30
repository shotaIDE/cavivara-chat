import 'package:house_worker/data/model/app_session.dart';
import 'package:house_worker/data/repository/account_restore_in_progress_repository.dart';
import 'package:house_worker/data/repository/not_linked_user_ids_repository.dart';
import 'package:house_worker/data/service/app_info_service.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/ui/app_initial_route.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'root_presenter.g.dart';

final _logger = Logger('RootPresenter');

/// アプリの初期ルート
///
/// アプリの起動時に表示される画面を決定するものであるため、
/// 依存関係の変更に伴った再計算はしない。
/// そのため、`watch` ではなく `read` を使用している。
@riverpod
Future<AppInitialRoute> appInitialRoute(Ref ref) async {
  // Remote Config ですでにフェッチされた値を有効化する
  await ref
      .read(updatedRemoteConfigKeysProvider.notifier)
      .ensureActivateFetchedRemoteConfigs();

  final minimumBuildNumber = ref.read(minimumBuildNumberProvider);
  if (minimumBuildNumber != null) {
    final currentAppVersion = await ref.read(currentAppVersionProvider.future);
    final currentBuildNumber = currentAppVersion.buildNumber;
    if (currentBuildNumber < minimumBuildNumber) {
      return const AppInitialRoute.updateApp();
    }
  }

  // 前回の入り直しが完了しないまま終了した場合、検証できていない認証状態が
  // 残っていることがある。サインイン済みか否かを見る前に確かめる。
  await _signOutUnverifiedAccount(ref);

  final isSignedIn = ref.read(isSignedInProvider);
  if (!isSignedIn) {
    return const AppInitialRoute.login();
  }

  return const AppInitialRoute.home();
}

/// 検証できていない認証状態が残っていればサインアウトする。
///
/// 入り直しは、認証に成功した後で「引き継ぎに使われていないアカウントか」を
/// 確かめる。認証状態は認証の時点で端末に書き込まれるため、確かめ終える前に
/// 終了されると、引き継いでいないアカウントのまま次の起動を迎える。起動時の
/// 判定はユーザーの存在しか見ないため、そのままホーム画面へ進んでしまう。
///
/// 引き継ぎに使われていないと分かっているアカウントは拒む。前回の手続きが
/// 完了していない場合は、結果が分からないため安全側に倒してサインアウトする。
/// 正しく引き継げていたアカウントであれば、もう一度入り直せば通る。
///
/// 確認に失敗した場合は何もしない。起動そのものを止めないためである。
Future<void> _signOutUnverifiedAccount(Ref ref) async {
  final authService = ref.read(authServiceProvider);

  final userId = authService.currentLinkedUserId;
  if (userId == null) {
    return;
  }

  final bool isInProgress;
  final Set<String> notLinkedUserIds;
  try {
    isInProgress = await ref.read(
      accountRestoreInProgressRepositoryProvider.future,
    );
    notLinkedUserIds = await ref.read(
      notLinkedUserIdsRepositoryProvider.future,
    );
  } on Exception catch (e) {
    _logger.warning('入り直しの手続きの記録を取得できませんでした', e);

    return;
  }

  if (!isInProgress && !notLinkedUserIds.contains(userId)) {
    return;
  }

  _logger.warning(
    'Signing out an account whose restore was not verified. '
    'in progress = $isInProgress',
  );

  await authService.signOut();

  if (isInProgress) {
    await ref.read(accountRestoreInProgressRepositoryProvider.notifier).clear();
  }
}

@riverpod
class CurrentAppSession extends _$CurrentAppSession {
  @override
  Future<AppSession> build() async {
    final isSignedIn = ref.watch(isSignedInProvider);
    if (!isSignedIn) {
      return AppSession.notSignedIn();
    }

    return AppSession.signedIn();
  }

  Future<void> signIn({required String userId}) async {
    state = AsyncValue.data(
      AppSession.signedIn(),
    );
  }

  Future<void> signOut() async {
    state = AsyncValue.data(AppSession.notSignedIn());
  }
}
