import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/repository/earned_badges_repository.dart';
import 'package:house_worker/data/service/user_database_service.dart';

import '../service/user_database_service_fake.dart';

void main() {
  group('EarnedBadgesRepository', () {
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
      test('初回起動時は空リストを返すこと', () async {
        final badges = await container.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(badges, isEmpty);
      });
    });

    group('バッジの追加', () {
      test('バッジを追加できること', () async {
        final notifier = container.read(
          earnedBadgesRepositoryProvider.notifier,
        );

        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );

        await notifier.add(badge);

        final badges = await container.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(badges.length, 1);
        expect(badges.first.badge, AppBadge.firstLaunch);
      });

      test('追加したバッジが蓄積されること', () async {
        final notifier = container.read(
          earnedBadgesRepositoryProvider.notifier,
        );

        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );

        await notifier.add(badge);

        // 新しいコンテナで再読み込みして蓄積を確認
        final newContainer = createContainer();
        addTearDown(newContainer.dispose);

        final reloadedBadges = await newContainer.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(reloadedBadges.length, 1);
        expect(reloadedBadges.first.badge, AppBadge.firstLaunch);
      });

      test('新しいバッジが先頭に追加されること', () async {
        final notifier = container.read(
          earnedBadgesRepositoryProvider.notifier,
        );

        final badge1 = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 10),
        );

        final badge2 = EarnedBadge(
          badge: AppBadge.plectrumConcertVol11,
          earnedAt: DateTime(2026, 6, 27, 12),
        );

        await notifier.add(badge1);
        await notifier.add(badge2);

        final badges = await container.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(badges.length, 2);
        // 最新が先頭
        expect(badges.first.earnedAt, DateTime(2026, 6, 27, 12));
        expect(badges.last.earnedAt, DateTime(2026, 6, 27, 10));
      });

      test('同じバッジを重ねて追加しても1件しか蓄積されないこと', () async {
        final notifier = container.read(
          earnedBadgesRepositoryProvider.notifier,
        );

        await notifier.add(
          EarnedBadge(
            badge: AppBadge.firstLaunch,
            earnedAt: DateTime(2026, 6, 27, 10),
          ),
        );
        await notifier.add(
          EarnedBadge(
            badge: AppBadge.firstLaunch,
            earnedAt: DateTime(2026, 6, 27, 12),
          ),
        );

        // 蓄積先ではバッジごとに1件に保たれる。読み直すまでの間も一覧に重なって
        // 見えないよう、画面に出している一覧でも1件になる。
        final badges = await container.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(badges.length, 1);
        expect(badges.first.earnedAt, DateTime(2026, 6, 27, 12));

        final newContainer = createContainer();
        addTearDown(newContainer.dispose);

        final reloadedBadges = await newContainer.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(reloadedBadges.length, 1);
        expect(reloadedBadges.first.earnedAt, DateTime(2026, 6, 27, 12));
      });
    });

    group('バッジの同時追加', () {
      test('同時に追加しても、いずれのバッジも失われないこと', () async {
        final repository = container.read(
          earnedBadgesRepositoryProvider.notifier,
        );

        // 読み出しと書き込みが直列化されていない場合、同じ一覧を読んだ追加同士で
        // 片方のバッジが失われる。
        await Future.wait<void>([
          repository.add(
            EarnedBadge(
              badge: AppBadge.firstLaunch,
              earnedAt: DateTime(2026, 12, 28, 21),
            ),
          ),
          repository.add(
            EarnedBadge(
              badge: AppBadge.plectrumConcertVol11,
              earnedAt: DateTime(2026, 12, 28, 22),
            ),
          ),
        ]);

        final badges = await container.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(badges.length, 2);
        expect(
          badges.map((earnedBadge) => earnedBadge.badge).toSet(),
          <AppBadge>{AppBadge.firstLaunch, AppBadge.plectrumConcertVol11},
        );
      });
    });

    group('バッジのリセット', () {
      test('獲得済みバッジをリセットできること', () async {
        final notifier = container.read(
          earnedBadgesRepositoryProvider.notifier,
        );

        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );

        await notifier.add(badge);
        await notifier.resetForDebug();

        final badges = await container.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(badges, isEmpty);
      });

      test('リセット後は蓄積された状態も空になること', () async {
        final notifier = container.read(
          earnedBadgesRepositoryProvider.notifier,
        );

        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );

        await notifier.add(badge);
        await notifier.resetForDebug();

        // 新しいコンテナで再読み込みして蓄積状態を確認
        final newContainer = createContainer();
        addTearDown(newContainer.dispose);

        final reloadedBadges = await newContainer.read(
          earnedBadgesRepositoryProvider.future,
        );

        expect(reloadedBadges, isEmpty);
      });
    });
  });
}
