import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/repository/seen_account_link_guide_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  group('SeenAccountLinkGuideRepository', () {
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      container = ProviderContainer();
    });

    tearDown(() {
      container.dispose();
    });

    /// 永続化済みの値を持った状態でコンテナを作り直す。
    void recreateContainerWithStoredValue({required bool stored}) {
      container.dispose();
      SharedPreferences.setMockInitialValues({
        PreferenceKey.seenAccountLinkGuide.name: stored,
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            PreferenceKey.seenAccountLinkGuide.name: stored,
          });
      container = ProviderContainer();
    }

    group('初期状態', () {
      test('永続化データがない場合は見ていないものとして扱われること', () async {
        final hasSeen = await container.read(
          seenAccountLinkGuideRepositoryProvider.future,
        );

        expect(hasSeen, isFalse);
      });

      test('永続化データが存在する場合は永続化された値で初期化されること', () async {
        recreateContainerWithStoredValue(stored: true);

        final hasSeen = await container.read(
          seenAccountLinkGuideRepositoryProvider.future,
        );

        expect(hasSeen, isTrue);
      });
    });

    group('markAsSeen', () {
      test('見たことが記録されること', () async {
        await container
            .read(seenAccountLinkGuideRepositoryProvider.notifier)
            .markAsSeen();

        final hasSeen = await container.read(
          seenAccountLinkGuideRepositoryProvider.future,
        );

        expect(hasSeen, isTrue);
      });

      test('重ねて記録しても見たままであること', () async {
        final repository = container.read(
          seenAccountLinkGuideRepositoryProvider.notifier,
        );

        await repository.markAsSeen();
        await repository.markAsSeen();

        final hasSeen = await container.read(
          seenAccountLinkGuideRepositoryProvider.future,
        );

        expect(hasSeen, isTrue);
      });
    });

    group('resetForDebug', () {
      test('記録が消えること', () async {
        final repository = container.read(
          seenAccountLinkGuideRepositoryProvider.notifier,
        );
        await repository.markAsSeen();

        await repository.resetForDebug();

        final hasSeen = await container.read(
          seenAccountLinkGuideRepositoryProvider.future,
        );

        expect(hasSeen, isFalse);
      });
    });
  });
}
