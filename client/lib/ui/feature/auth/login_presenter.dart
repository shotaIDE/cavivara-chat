import 'package:house_worker/data/model/sign_in_result.dart';
import 'package:house_worker/data/repository/account_restore_in_progress_repository.dart';
import 'package:house_worker/data/repository/not_linked_user_ids_repository.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/ui/root_presenter.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'login_presenter.g.dart';

@riverpod
class StartResult extends _$StartResult {
  final _logger = Logger('StartResult');

  @override
  Future<void> build() async {
    // 認証を待つ間に、参照先のプロバイダーが破棄されないよう購読してこの
    // プロバイダーの生存期間中は保持する。`keepAlive()` が保持するのは自分自身
    // だけであり、`read` で取得した相手は別に保持しなければならない。
    //
    // 破棄されると、認証に成功した後の `signIn` が破棄済みの notifier への
    // 書き込みになり、ホーム画面へ進めない。
    ref
      ..listen(currentAppSessionProvider, (_, _) {})
      ..listen(notLinkedUserIdsRepositoryProvider, (_, _) {})
      ..listen(accountRestoreInProgressRepositoryProvider, (_, _) {});

    return;
  }

  Future<void> startWithGoogle() async {
    await _startWithAccount(
      (authService) => authService.signInWithGoogle(),
      providerName: 'Google',
    );
  }

  Future<void> startWithApple() async {
    await _startWithAccount(
      (authService) => authService.signInWithApple(),
      providerName: 'Apple',
    );
  }

  Future<void> startWithoutAccount() async {
    // 呼び出し元はこのプロバイダーを監視しないため、提供元の画面を開いている間に
    // 破棄されうる。ref への参照は await より前に済ませる。
    final authService = ref.read(authServiceProvider);

    state = const AsyncValue.loading();

    final keepAliveLink = ref.keepAlive();

    try {
      await authService.signInAnonymously();
    } finally {
      keepAliveLink.close();
    }
  }

  /// 引き継いだアカウントでサインインし、アプリのセッションを開始する。
  ///
  /// 引き継ぎに使われていないアカウントが選ばれた場合、Firebase はそのアカウントで
  /// 新しいユーザーを作る。この導線は入り直しのためのものであり、そのまま進ませると
  /// 元のアカウントに戻れたと誤解させる。作られたユーザーを後始末し、失敗として
  /// ログイン画面に留める。
  ///
  /// 後始末の削除に失敗すると、空のユーザーが残る。そのユーザーで再び試すと新規
  /// ではなくなるため、新規か否かだけでは判別できない。削除できなかったユーザーID を
  /// 記録しておき、突き合わせて拒む。
  ///
  /// 提供元の画面を開いている間、このプロバイダーは呼び出し元から監視されない
  /// ため自動破棄されうる。破棄されると `ref` が無効になり、サインインに成功した
  /// 直後のセッション開始で例外になってホーム画面へ進めない。そのため、ref への
  /// 参照はすべて await より前に済ませ、処理の間は明示的に保持する。
  Future<void> _startWithAccount(
    Future<SignInResult> Function(AuthService) signIn, {
    required String providerName,
  }) async {
    final authService = ref.read(authServiceProvider);
    final currentAppSession = ref.read(currentAppSessionProvider.notifier);
    final notLinkedUserIdsFuture = ref.read(
      notLinkedUserIdsRepositoryProvider.future,
    );
    final notLinkedUserIds = ref.read(
      notLinkedUserIdsRepositoryProvider.notifier,
    );
    final restoreInProgress = ref.read(
      accountRestoreInProgressRepositoryProvider.notifier,
    );

    state = const AsyncValue.loading();

    final keepAliveLink = ref.keepAlive();

    try {
      final knownNotLinkedUserIds = await _readNotLinkedUserIds(
        notLinkedUserIdsFuture,
      );

      // 認証に成功した時点で、Firebase は認証状態を端末に書き込む。そこから
      // 後始末を終えるまでの間に終了されると、検証できていない認証状態だけが
      // 残る。認証を始める前に記録しておき、起動時に拾えるようにする。
      await restoreInProgress.markStarted();

      final SignInResult result;
      try {
        result = await signIn(authService);
      } on Exception {
        // 認証が失敗した場合、認証状態は作られていないのが通常である。残って
        // いないことを確かめたうえで記録を消す。残したままにすると、この後に
        // 正しく結びつけたアカウントまで、次回起動で未検証として扱われる。
        await _clearRestoreMarkerIfSignedOut(authService, restoreInProgress);

        rethrow;
      }

      final userId = result.userId;
      if (result.isNewUser || knownNotLinkedUserIds.contains(userId)) {
        _logger.warning(
          '$providerName sign-in resulted in an account that is not linked to '
          'any existing user. new user = ${result.isNewUser}',
        );

        // 削除より先に記録する。削除の途中で終了されても、次に同じアカウントで
        // 試されたときに拒めるようにするためである。削除できた場合はそのIDが
        // 再び現れることはないため、記録が残っていても害はない。
        //
        // 記録に失敗しても後始末は必ず行う。記録できないことを理由に、認証状態を
        // 残したまま終えてはならない。
        try {
          await notLinkedUserIds.add(userId);
        } on Exception catch (e) {
          _logger.warning('引き継がれていないユーザーID を記録できませんでした', e);
        }

        await authService.deleteCurrentUser();

        // 認証状態を消せた場合にのみ記録を消す。消せなかった場合は残したままに
        // して、起動時の確認でサインアウトさせる。
        await _clearRestoreMarkerIfSignedOut(authService, restoreInProgress);

        throw const AccountNotLinkedException();
      }

      _logger.info('$providerName sign-in successful. User ID = $userId');

      await currentAppSession.signIn(userId: userId);

      // 引き継ぎ済みのアカウントであると確かめられたため、記録を消す。
      await _clearRestoreMarker(restoreInProgress);
    } finally {
      keepAliveLink.close();
    }
  }

  /// 認証状態が残っていない場合にのみ、手続きの記録を消す。
  ///
  /// 残っている場合は、検証できていない認証状態であるため記録を残し、起動時の
  /// 確認に委ねる。
  Future<void> _clearRestoreMarkerIfSignedOut(
    AuthService authService,
    AccountRestoreInProgressRepository restoreInProgress,
  ) async {
    if (authService.currentLinkedUserId != null) {
      return;
    }

    await _clearRestoreMarker(restoreInProgress);
  }

  /// 手続きの記録を消す。
  ///
  /// 消せなくても、起動時の確認で改めてサインアウトされるだけであるため、失敗は
  /// 握りつぶす。呼び出し元の結果を、記録の消去の失敗で塗り替えない。
  Future<void> _clearRestoreMarker(
    AccountRestoreInProgressRepository restoreInProgress,
  ) async {
    try {
      await restoreInProgress.clear();
    } on Exception catch (e) {
      _logger.warning('入り直しの手続きの記録を消せませんでした', e);
    }
  }

  /// 削除できずに残ったユーザーID の一覧を読み出す。
  ///
  /// 取得できなかった場合は空として扱い、新規か否かだけで判断する。記録を読めない
  /// ことを理由に、入り直せるはずの人を拒むことは避ける。
  Future<Set<String>> _readNotLinkedUserIds(
    Future<Set<String>> notLinkedUserIdsFuture,
  ) async {
    try {
      return await notLinkedUserIdsFuture;
    } on Exception catch (e) {
      _logger.warning('引き継がれていないユーザーID の記録を取得できませんでした', e);

      return const {};
    }
  }
}
