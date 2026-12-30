import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/repository/account_restore_in_progress_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  group('AccountRestoreInProgressRepository', () {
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

    test('永続化データがない場合は手続き中でないこと', () async {
      final isInProgress = await container.read(
        accountRestoreInProgressRepositoryProvider.future,
      );

      expect(isInProgress, isFalse);
    });

    test('前回の手続きが残っている場合は手続き中として扱われること', () async {
      container.dispose();
      SharedPreferences.setMockInitialValues({
        PreferenceKey.accountRestoreInProgress.name: true,
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            PreferenceKey.accountRestoreInProgress.name: true,
          });
      container = ProviderContainer();

      final isInProgress = await container.read(
        accountRestoreInProgressRepositoryProvider.future,
      );

      expect(isInProgress, isTrue);
    });

    test('手続きの開始が記録されること', () async {
      await container
          .read(accountRestoreInProgressRepositoryProvider.notifier)
          .markStarted();

      final isInProgress = await container.read(
        accountRestoreInProgressRepositoryProvider.future,
      );

      expect(isInProgress, isTrue);
    });

    test('手続きを終えると記録が消えること', () async {
      final repository = container.read(
        accountRestoreInProgressRepositoryProvider.notifier,
      );

      await repository.markStarted();
      await repository.clear();

      final isInProgress = await container.read(
        accountRestoreInProgressRepositoryProvider.future,
      );

      expect(isInProgress, isFalse);
    });

    test('開始していない状態で終えても手続き中にならないこと', () async {
      await container
          .read(accountRestoreInProgressRepositoryProvider.notifier)
          .clear();

      final isInProgress = await container.read(
        accountRestoreInProgressRepositoryProvider.future,
      );

      expect(isInProgress, isFalse);
    });
  });
}
