import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/user_profile.dart';
import 'package:house_worker/data/repository/seen_account_link_guide_repository.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  const anonymousProfile = UserProfileAnonymous(id: 'test-id');
  const googleProfile = UserProfileWithGoogleAccount(
    id: 'test-id',
    displayName: 'テストユーザー',
    email: 'test@example.com',
    photoUrl: null,
  );

  late ProviderContainer container;

  ProviderContainer createContainer({
    required bool enableAccountLink,
    required bool enableAccountLinkGuide,
    UserProfile profile = anonymousProfile,
  }) {
    // 連鎖する非同期プロバイダーを、テストの間は購読したまま保つ。
    //
    // `container.read(プロバイダー.future)` は `read` を抜けた時点で購読を閉じる。
    // そのため、ストリームである `currentUserProfileProvider` が最初の値を出す前に
    // 連鎖ごと破棄され、`ProviderDisposedException` になる。
    return ProviderContainer(
        overrides: [
          enableAccountLinkProvider.overrideWith((_) => enableAccountLink),
          enableAccountLinkGuideProvider.overrideWith(
            (_) => enableAccountLinkGuide,
          ),
          currentUserProfileProvider.overrideWith((_) => Stream.value(profile)),
        ],
      )
      ..listen(canLinkAccountProvider, (_, _) {})
      ..listen(isAccountLinkGuideVisibleProvider, (_, _) {})
      ..listen(hasUnreadAccountLinkGuideProvider, (_, _) {});
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDown(() {
    container.dispose();
  });

  group('canLinkAccount', () {
    test('機能が有効でゲストユーザーの場合は引き継げること', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: false,
      );

      expect(await container.read(canLinkAccountProvider.future), isTrue);
    });

    test('機能が有効化されていない場合は引き継げないこと', () async {
      container = createContainer(
        enableAccountLink: false,
        enableAccountLinkGuide: false,
      );

      expect(await container.read(canLinkAccountProvider.future), isFalse);
    });

    test('すでにアカウントで利用している場合は引き継げないこと', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: false,
        profile: googleProfile,
      );

      expect(await container.read(canLinkAccountProvider.future), isFalse);
    });
  });

  group('isAccountLinkGuideVisible', () {
    test('機能と案内の両方が有効な場合は案内を表示すること', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: true,
      );

      expect(
        await container.read(isAccountLinkGuideVisibleProvider.future),
        isTrue,
      );
    });

    test('案内だけを有効にしても表示しないこと', () async {
      container = createContainer(
        enableAccountLink: false,
        enableAccountLinkGuide: true,
      );

      expect(
        await container.read(isAccountLinkGuideVisibleProvider.future),
        isFalse,
      );
    });

    test('機能だけを有効にした場合は案内を表示しないこと', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: false,
      );

      expect(
        await container.read(isAccountLinkGuideVisibleProvider.future),
        isFalse,
      );
    });

    test('すでにアカウントで利用している場合は案内を表示しないこと', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: true,
        profile: googleProfile,
      );

      expect(
        await container.read(isAccountLinkGuideVisibleProvider.future),
        isFalse,
      );
    });
  });

  group('hasUnreadAccountLinkGuide', () {
    test('案内を表示する状態で、まだ見ていない場合は印を出すこと', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: true,
      );

      expect(
        await container.read(hasUnreadAccountLinkGuideProvider.future),
        isTrue,
      );
    });

    test('案内を見た後は印を出さないこと', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: true,
      );

      await container
          .read(seenAccountLinkGuideRepositoryProvider.notifier)
          .markAsSeen();

      expect(
        await container.read(hasUnreadAccountLinkGuideProvider.future),
        isFalse,
      );
    });

    test('案内を表示しない状態では、見ていなくても印を出さないこと', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: false,
      );

      expect(
        await container.read(hasUnreadAccountLinkGuideProvider.future),
        isFalse,
      );
    });
  });

  group('AccountLinkGuideSeenMarker', () {
    test('案内を表示する状態では見たことが記録されること', () async {
      container = createContainer(
        enableAccountLink: true,
        enableAccountLinkGuide: true,
      );

      await container
          .read(accountLinkGuideSeenMarkerProvider.notifier)
          .markAsSeen();

      expect(
        await container.read(seenAccountLinkGuideRepositoryProvider.future),
        isTrue,
      );
    });

    test('案内を表示しない状態では記録しないこと', () async {
      container = createContainer(
        enableAccountLink: false,
        enableAccountLinkGuide: false,
      );

      await container
          .read(accountLinkGuideSeenMarkerProvider.notifier)
          .markAsSeen();

      expect(
        await container.read(seenAccountLinkGuideRepositoryProvider.future),
        isFalse,
      );
    });
  });
}
