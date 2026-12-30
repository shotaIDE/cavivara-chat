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
  // 読み出しと記録の消去を終えるまで、リポジトリが破棄されないよう購読して
  // 保持する。`read` で取得した Future は、自動破棄の猶予を超えると完了前に
  // 破棄され、確認そのものが失敗する。
  ref
    ..listen(accountRestoreInProgressRepositoryProvider, (_, _) {})
    ..listen(notLinkedUserIdsRepositoryProvider, (_, _) {});

  final authService = ref.read(authServiceProvider);

  final bool isInProgress;
  try {
    isInProgress = await ref.read(
      accountRestoreInProgressRepositoryProvider.future,
    );
  } on Exception catch (e) {
    _logger.warning('入り直しの手続きの記録を取得できませんでした', e);

    return;
  }

  final userId = authService.currentLinkedUserId;
  if (userId == null) {
    // 認証状態が残っていない。前回の手続きは、認証に至らずに終わったか、すでに
    // 後始末が済んでいる。記録を残したままにすると、この後に正しく結びつけた
    // アカウントまで、次回起動で未検証として扱ってしまうため、ここで消す。
    if (isInProgress) {
      await _clearRestoreMarker(ref);
    }

    return;
  }

  final notLinkedUserIds = await _readNotLinkedUserIds(ref);

  if (!isInProgress && !notLinkedUserIds.contains(userId)) {
    return;
  }

  _logger.warning(
    'Signing out an account whose restore was not verified. '
    'in progress = $isInProgress',
  );

  await authService.signOut();

  if (isInProgress) {
    await _clearRestoreMarker(ref);
  }
}

/// 引き継がれていないユーザーID の記録を読み出す。
///
/// 取得できなかった場合は空として扱う。手続きが完了していないか否かの判定は
/// 済んでいるため、確認そのものを諦めない。
Future<Set<String>> _readNotLinkedUserIds(Ref ref) async {
  try {
    return await ref.read(notLinkedUserIdsRepositoryProvider.future);
  } on Exception catch (e) {
    _logger.warning('引き継がれていないユーザーID の記録を取得できませんでした', e);

    return const {};
  }
}

/// 入り直しの手続きの記録を消す。
///
/// 消せなくても起動は続ける。次回の起動で改めて確認されるだけであるため、
/// 失敗で起動を止めない。
Future<void> _clearRestoreMarker(Ref ref) async {
  try {
    await ref.read(accountRestoreInProgressRepositoryProvider.notifier).clear();
  } on Exception catch (e) {
    _logger.warning('入り直しの手続きの記録を消せませんでした', e);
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
