import 'package:house_worker/data/model/app_session.dart';
import 'package:house_worker/data/repository/user_data_repository.dart';
import 'package:house_worker/data/service/app_info_service.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/ui/app_initial_route.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'root_presenter.g.dart';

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

  final isSignedIn = ref.read(isSignedInProvider);
  if (!isSignedIn) {
    return const AppInitialRoute.login();
  }

  // ユーザーの情報は Firestore に蓄積する。まだ文書がない場合に備えて、ホーム画面に
  // 進む前に用意しておく。用意できなくても起動は止めない。
  await setUpUserDataIfSignedIn(ref);

  return const AppInitialRoute.home();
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
