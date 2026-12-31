import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/user_database_service.dart';

import '../service/user_database_service_fake.dart';

void main() {
  group('VivaPointRepository', () {
    late UserDatabaseServiceFake userDatabaseService;
    late ProviderContainer container;

    /// 蓄積先を共有したまま、新しいコンテナを作る。
    ///
    /// アプリを立ち上げ直したときのように、保存済みの値から読み直せることを
    /// 確かめるために使う。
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
      test('蓄積データがない場合は0が返されること', () async {
        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );

        expect(vivaPoint, equals(0));
      });

      test('蓄積データが存在する場合は蓄積された値で初期化されること', () async {
        container.dispose();
        userDatabaseService = UserDatabaseServiceFake(totalVivaPoint: 10);
        container = createContainer();

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );

        expect(vivaPoint, equals(10));
      });
    });

    group('VPの同時加算', () {
      test('同時に加算しても、いずれの加算も失われないこと', () async {
        final repository = container.read(vivaPointRepositoryProvider.notifier);

        // 読み出しと書き込みが直列化されていない場合、同じ値を読んだ加算同士で
        // 片方の結果が失われ、合計が一致しない。
        await Future.wait<int>([
          repository.addPoint(1),
          repository.addPoint(2),
          repository.addPoint(3),
        ]);

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );

        expect(vivaPoint, equals(6));
      });
    });

    group('VPの設定', () {
      test('VPを設定できること', () async {
        await container
            .read(vivaPointRepositoryProvider.notifier)
            .setPoint(100);

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );
        expect(vivaPoint, equals(100));
      });

      test('VPを複数回設定した場合に最後の値が保存されること', () async {
        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );

        await notifier.setPoint(50);
        await notifier.setPoint(75);

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );
        expect(vivaPoint, equals(75));
      });

      test('VPが設定されて蓄積されること', () async {
        await container
            .read(vivaPointRepositoryProvider.notifier)
            .setPoint(200);

        final newContainer = createContainer();
        addTearDown(newContainer.dispose);
        final vivaPoint = await newContainer.read(
          vivaPointRepositoryProvider.future,
        );

        expect(vivaPoint, equals(200));
      });

      test('既存のVPを上書きできること', () async {
        container.dispose();
        userDatabaseService = UserDatabaseServiceFake(totalVivaPoint: 100);
        container = createContainer();

        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );
        await notifier.setPoint(300);

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );
        expect(vivaPoint, equals(300));
      });
    });

    group('VPの加算', () {
      test('初期状態からdeltaを加算できること', () async {
        await container.read(vivaPointRepositoryProvider.notifier).addPoint(10);

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );
        expect(vivaPoint, equals(10));
      });

      test('既存のVPにdeltaを加算できること', () async {
        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );

        await notifier.setPoint(100);
        await notifier.addPoint(5);

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );
        expect(vivaPoint, equals(105));
      });

      test('加算が蓄積されること', () async {
        await container.read(vivaPointRepositoryProvider.notifier).addPoint(50);

        final newContainer = createContainer();
        addTearDown(newContainer.dispose);
        final vivaPoint = await newContainer.read(
          vivaPointRepositoryProvider.future,
        );

        expect(vivaPoint, equals(50));
      });

      test('別の端末で加算された分も含めて蓄積されること', () async {
        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );

        // 画面に出ている値をもとに上書きすると、その間に別の経路で加算された分が
        // 失われる。加算は追記で行うため、読み出していない分も残る。
        await notifier.addPoint(10);
        await userDatabaseService.addTotalVivaPoint(5);
        await notifier.addPoint(10);

        expect(userDatabaseService.totalVivaPoint, equals(25));
      });
    });

    group('VPのリセット', () {
      test('リセット後に0になること', () async {
        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );

        await notifier.setPoint(100);
        await notifier.reset();

        final vivaPoint = await container.read(
          vivaPointRepositoryProvider.future,
        );
        expect(vivaPoint, equals(0));
      });

      test('リセットが蓄積されること', () async {
        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );

        await notifier.setPoint(100);
        await notifier.reset();

        final newContainer = createContainer();
        addTearDown(newContainer.dispose);
        final vivaPoint = await newContainer.read(
          vivaPointRepositoryProvider.future,
        );

        expect(vivaPoint, equals(0));
      });
    });

    group('状態通知', () {
      test('VP設定でプロバイダーが通知されること', () async {
        // 初期化のために一度読み込む
        await container.read(vivaPointRepositoryProvider.future);

        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );
        var notificationCount = 0;

        container.listen<AsyncValue<int>>(
          vivaPointRepositoryProvider,
          (previous, next) {
            notificationCount++;
          },
        );

        await notifier.setPoint(50);
        expect(notificationCount, equals(1));

        await notifier.setPoint(100);
        expect(notificationCount, equals(2));
      });

      test('リセットでプロバイダーが通知されること', () async {
        // 初期化のために一度読み込む
        await container.read(vivaPointRepositoryProvider.future);

        final notifier = container.read(
          vivaPointRepositoryProvider.notifier,
        );
        var notificationCount = 0;

        container.listen<AsyncValue<int>>(
          vivaPointRepositoryProvider,
          (previous, next) {
            notificationCount++;
          },
        );

        await notifier.setPoint(100);
        await notifier.reset();
        expect(notificationCount, equals(2));
      });
    });
  });
}
