import 'package:house_worker/data/model/sign_in_result.dart';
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
    // 認証を待つ間にセッションのプロバイダーが破棄されないよう、購読してこの
    // プロバイダーの生存期間中は保持する。`keepAlive()` が保持するのは自分自身
    // だけであり、`read` で取得した相手は別に保持しなければならない。
    //
    // 破棄されると、認証に成功した後の `signIn` が破棄済みの notifier への
    // 書き込みになり、ホーム画面へ進めない。
    ref.listen(currentAppSessionProvider, (_, _) {});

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

    state = const AsyncValue.loading();

    final keepAliveLink = ref.keepAlive();

    try {
      final result = await signIn(authService);

      final userId = result.userId;
      if (result.isNewUser) {
        _logger.warning(
          '$providerName sign-in created a new user. '
          'The account is not linked to any existing user.',
        );

        await authService.deleteCurrentUser();

        throw const AccountNotLinkedException();
      }

      _logger.info('$providerName sign-in successful. User ID = $userId');

      await currentAppSession.signIn(userId: userId);
    } finally {
      keepAliveLink.close();
    }
  }
}
