import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/repository/login_bonus_granted_dates_repository.dart';
import 'package:house_worker/data/service/user_database_service.dart';

import '../service/user_database_service_fake.dart';

void main() {
  group('LoginBonusGrantedDatesRepository', () {
    late UserDatabaseServiceFake userDatabaseService;
    late ProviderContainer container;

    /// 蓄積先を共有したまま、新しいコンテナを作る。
    ProviderContainer createContainer() {
      return ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
        ],
      );
    }

    setUp(() {
      userDatabaseService = UserDatabaseServiceFake();
      container = createContainer();
    });

    tearDown(() {
      container.dispose();
    });

    group('初期状態', () {
      test('蓄積データがない場合は空のリストが返されること', () async {
        final dates = await container.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );

        expect(dates, isEmpty);
      });

      test('蓄積データが存在する場合は蓄積された値で初期化されること', () async {
        container.dispose();
        userDatabaseService = UserDatabaseServiceFake(
          loginBonusGrantedDates: [
            DateTime(2026, 6, 19),
            DateTime(2026, 6, 20),
          ],
        );
        container = createContainer();

        final dates = await container.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );

        expect(dates, equals([DateTime(2026, 6, 19), DateTime(2026, 6, 20)]));
      });
    });

    group('付与日の追加', () {
      test('付与日を追加できること', () async {
        await container
            .read(loginBonusGrantedDatesRepositoryProvider.notifier)
            .add(DateTime(2026, 6, 20));

        final dates = await container.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );
        expect(dates, equals([DateTime(2026, 6, 20)]));
      });

      test('複数の付与日を追加した場合に全て保持されること', () async {
        final notifier = container.read(
          loginBonusGrantedDatesRepositoryProvider.notifier,
        );

        await notifier.add(DateTime(2026, 6, 19));
        await notifier.add(DateTime(2026, 6, 20));

        final dates = await container.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );
        expect(dates, equals([DateTime(2026, 6, 19), DateTime(2026, 6, 20)]));
      });

      test('同一日付を重複して追加した場合は1件のみ保持されること', () async {
        final notifier = container.read(
          loginBonusGrantedDatesRepositoryProvider.notifier,
        );

        await notifier.add(DateTime(2026, 6, 20));
        await notifier.add(DateTime(2026, 6, 20));

        final dates = await container.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );
        expect(dates, equals([DateTime(2026, 6, 20)]));
      });

      test('時刻付きのDateTimeを渡した場合に日付のみに正規化されること', () async {
        await container
            .read(loginBonusGrantedDatesRepositoryProvider.notifier)
            .add(DateTime(2026, 6, 20, 12, 34, 56));

        final dates = await container.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );
        expect(dates, equals([DateTime(2026, 6, 20)]));
      });

      test('付与日が蓄積されること', () async {
        await container
            .read(loginBonusGrantedDatesRepositoryProvider.notifier)
            .add(DateTime(2026, 6, 20));

        final newContainer = createContainer();
        addTearDown(newContainer.dispose);
        final dates = await newContainer.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );

        expect(dates, equals([DateTime(2026, 6, 20)]));
      });
    });

    group('付与日のリセット', () {
      test('リセット後に空のリストになること', () async {
        final notifier = container.read(
          loginBonusGrantedDatesRepositoryProvider.notifier,
        );

        await notifier.add(DateTime(2026, 6, 20));
        await notifier.resetForDebug();

        final dates = await container.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );
        expect(dates, isEmpty);
      });

      test('リセットが蓄積されること', () async {
        final notifier = container.read(
          loginBonusGrantedDatesRepositoryProvider.notifier,
        );

        await notifier.add(DateTime(2026, 6, 20));
        await notifier.resetForDebug();

        final newContainer = createContainer();
        addTearDown(newContainer.dispose);
        final dates = await newContainer.read(
          loginBonusGrantedDatesRepositoryProvider.future,
        );

        expect(dates, isEmpty);
      });
    });
  });
}
