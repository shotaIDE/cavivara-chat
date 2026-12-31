import 'package:house_worker/data/repository/user_data_repository.dart';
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
    return;
  }

  Future<void> startWithGoogle() async {
    state = const AsyncValue.loading();

    final authService = ref.read(authServiceProvider);
    final result = await authService.signInWithGoogle();

    final userId = result.userId;
    final isNewUser = result.isNewUser;
    _logger.info(
      'Google sign-in successful. User ID = $userId, new user = $isNewUser',
    );

    await setUpUserData(ref);

    await ref.read(currentAppSessionProvider.notifier).signIn(userId: userId);
  }

  Future<void> startWithApple() async {
    state = const AsyncValue.loading();

    final authService = ref.read(authServiceProvider);
    final result = await authService.signInWithApple();

    final userId = result.userId;
    final isNewUser = result.isNewUser;
    _logger.info(
      'Apple sign-in successful. User ID = $userId, new user = $isNewUser',
    );

    await setUpUserData(ref);

    await ref.read(currentAppSessionProvider.notifier).signIn(userId: userId);
  }

  Future<void> startWithoutAccount() async {
    state = const AsyncValue.loading();

    final authService = ref.read(authServiceProvider);
    await authService.signInAnonymously();

    // ユーザーの情報は Firestore に蓄積する。ホーム画面で読み書きが始まる前に
    // 文書を用意しておく。
    await setUpUserData(ref);
  }
}
