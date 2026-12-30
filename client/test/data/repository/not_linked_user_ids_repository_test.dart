import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/repository/not_linked_user_ids_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  group('NotLinkedUserIdsRepository', () {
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

    test('永続化データがない場合は空であること', () async {
      final userIds = await container.read(
        notLinkedUserIdsRepositoryProvider.future,
      );

      expect(userIds, isEmpty);
    });

    test('永続化データが存在する場合は永続化された値で初期化されること', () async {
      container.dispose();
      const stored = ['user-1', 'user-2'];
      SharedPreferences.setMockInitialValues({
        PreferenceKey.notLinkedUserIds.name: stored,
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            PreferenceKey.notLinkedUserIds.name: stored,
          });
      container = ProviderContainer();

      final userIds = await container.read(
        notLinkedUserIdsRepositoryProvider.future,
      );

      expect(userIds, {'user-1', 'user-2'});
    });

    test('記録したユーザーIDが保持されること', () async {
      await container
          .read(notLinkedUserIdsRepositoryProvider.notifier)
          .add('user-1');

      final userIds = await container.read(
        notLinkedUserIdsRepositoryProvider.future,
      );

      expect(userIds, {'user-1'});
    });

    test('複数のユーザーIDを記録できること', () async {
      final repository = container.read(
        notLinkedUserIdsRepositoryProvider.notifier,
      );

      await repository.add('user-1');
      await repository.add('user-2');

      final userIds = await container.read(
        notLinkedUserIdsRepositoryProvider.future,
      );

      expect(userIds, {'user-1', 'user-2'});
    });

    test('同じユーザーIDを重ねて記録しても増えないこと', () async {
      final repository = container.read(
        notLinkedUserIdsRepositoryProvider.notifier,
      );

      await repository.add('user-1');
      await repository.add('user-1');

      final userIds = await container.read(
        notLinkedUserIdsRepositoryProvider.future,
      );

      expect(userIds, {'user-1'});
    });
  });
}
