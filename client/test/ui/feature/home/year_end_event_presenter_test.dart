import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/year_end_event_guide.dart';
import 'package:house_worker/data/model/year_end_event_phase.dart';
import 'package:house_worker/data/model/year_end_event_stage.dart';
import 'package:house_worker/data/repository/earned_badges_repository.dart';
import 'package:house_worker/data/repository/seen_year_end_event_guide_stages_repository.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../data/service/user_database_service_fake.dart';

/// ユーザーの情報の蓄積先。
///
/// Firestore は Firebase の初期化を必要とするため、単体テストでは記憶上の偽物に
/// 差し替える。テストごとに作り直す。
late UserDatabaseServiceFake userDatabaseService;

/// Remote Config は Firebase の初期化を必要とするため、単体テストでは値を上書きする。
///
/// [stage] が null の場合は、Remote Config にパラメーターを設定していない状態を表す。
ProviderContainer createContainer({YearEndEventStage? stage}) {
  return ProviderContainer(
    overrides: [
      yearEndEventStage2026To2027Provider.overrideWith((_) => stage),
      userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
    ],
  );
}

void main() {
  setUp(() {
    userDatabaseService = UserDatabaseServiceFake();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('currentYearEndEventPhase', () {
    test('段階が未設定の場合は null を返すこと', () {
      final container = createContainer();
      addTearDown(container.dispose);

      expect(container.read(currentYearEndEventPhaseProvider), isNull);
    });

    test('開催前の場合は null を返すこと', () {
      final container = createContainer(stage: YearEndEventStage.upcoming);
      addTearDown(container.dispose);

      expect(container.read(currentYearEndEventPhaseProvider), isNull);
    });

    test('年の瀬の場合は年の瀬を返すこと', () {
      final container = createContainer(stage: YearEndEventStage.yearEnd);
      addTearDown(container.dispose);

      expect(
        container.read(currentYearEndEventPhaseProvider),
        YearEndEventPhase.yearEnd,
      );
    });

    test('年明けの場合は年明けを返すこと', () {
      final container = createContainer(stage: YearEndEventStage.newYear);
      addTearDown(container.dispose);

      expect(
        container.read(currentYearEndEventPhaseProvider),
        YearEndEventPhase.newYear,
      );
    });

    test('開催後の場合は null を返すこと', () {
      final container = createContainer(stage: YearEndEventStage.ended);
      addTearDown(container.dispose);

      expect(container.read(currentYearEndEventPhaseProvider), isNull);
    });
  });

  group('YearEndEventPresenter - 開催期間外', () {
    // 機能を有効にするまで一般ユーザーに影響しないことを保証する回帰テスト。
    test('バッジもVPも付与されず、祝福の待ち行列も空のままであること', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );
      final totalVP = await container.read(vivaPointRepositoryProvider.future);

      expect(badges, isEmpty);
      expect(totalVP, 0);
      expect(container.read(yearEndEventBadgeQueueProvider), isEmpty);
    });
  });

  group('YearEndEventPresenter - 年の瀬の期間', () {
    late ProviderContainer container;

    setUp(() {
      container = createContainer(stage: YearEndEventStage.yearEnd);
    });

    tearDown(() {
      container.dispose();
    });

    test('会話するとバッジとVPが付与されること', () async {
      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );
      final totalVP = await container.read(vivaPointRepositoryProvider.future);

      expect(badges.length, 1);
      expect(badges.first.badge, AppBadge.yearEnd2026);
      expect(totalVP, yearEndEventPhaseBadgeVP);
    });

    test('獲得したバッジが祝福の待ち行列に積まれること', () async {
      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final queue = container.read(yearEndEventBadgeQueueProvider);

      expect(queue.length, 1);
      expect(queue.first.badge, AppBadge.yearEnd2026);
    });

    test('片方の期間だけでは相棒バッジが付与されないこと', () async {
      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );

      expect(
        badges.any((badge) => badge.badge == yearCrossingBadge),
        isFalse,
      );
    });

    test('同じ期間に再度会話しても二重に付与されないこと', () async {
      final presenter = container.read(yearEndEventPresenterProvider.notifier);

      await presenter.tryAwardOnMessageSent();
      await presenter.tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );
      final totalVP = await container.read(vivaPointRepositoryProvider.future);

      expect(badges.length, 1);
      expect(totalVP, yearEndEventPhaseBadgeVP);
    });
  });

  group('YearEndEventPresenter - 年明けの期間', () {
    late ProviderContainer container;

    setUp(() {
      container = createContainer(stage: YearEndEventStage.newYear);
    });

    tearDown(() {
      container.dispose();
    });

    test('年の瀬のバッジが未獲得の場合は相棒バッジが付与されないこと', () async {
      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );
      final totalVP = await container.read(vivaPointRepositoryProvider.future);

      expect(badges.length, 1);
      expect(badges.first.badge, AppBadge.newYear2027);
      expect(totalVP, yearEndEventPhaseBadgeVP);
    });

    test('年の瀬のバッジを獲得済みの場合は相棒バッジも併せて付与されること', () async {
      await container
          .read(earnedBadgesRepositoryProvider.notifier)
          .add(
            EarnedBadge(
              badge: AppBadge.yearEnd2026,
              earnedAt: DateTime(2026, 12, 28, 21),
            ),
          );

      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );
      final totalVP = await container.read(vivaPointRepositoryProvider.future);

      expect(badges.length, 3);
      expect(
        badges.map((badge) => badge.badge),
        containsAll(<AppBadge>[
          AppBadge.yearEnd2026,
          AppBadge.newYear2027,
          yearCrossingBadge,
        ]),
      );
      expect(totalVP, yearEndEventPhaseBadgeVP + yearCrossingBadgeVP);
    });

    test('相棒バッジは期間のバッジの後に待ち行列へ積まれること', () async {
      await container
          .read(earnedBadgesRepositoryProvider.notifier)
          .add(
            EarnedBadge(
              badge: AppBadge.yearEnd2026,
              earnedAt: DateTime(2026, 12, 28, 21),
            ),
          );

      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final queue = container.read(yearEndEventBadgeQueueProvider);

      expect(
        queue.map((earnedBadge) => earnedBadge.badge).toList(),
        <AppBadge>[AppBadge.newYear2027, yearCrossingBadge],
      );
    });

    test('期間のバッジを獲得済みでも、両期間が揃っていれば相棒バッジが付与されること', () async {
      // 付与が途中で中断し、期間のバッジだけが残った状態を再現する。
      final earnedBadgesRepository = container.read(
        earnedBadgesRepositoryProvider.notifier,
      );
      await earnedBadgesRepository.add(
        EarnedBadge(
          badge: AppBadge.yearEnd2026,
          earnedAt: DateTime(2026, 12, 28, 21),
        ),
      );
      await earnedBadgesRepository.add(
        EarnedBadge(
          badge: AppBadge.newYear2027,
          earnedAt: DateTime(2027, 1, 2, 10),
        ),
      );

      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );
      final totalVP = await container.read(vivaPointRepositoryProvider.future);

      expect(
        badges.where((badge) => badge.badge == yearCrossingBadge).length,
        1,
      );
      // 期間のバッジは獲得済みのため、相棒バッジの分だけが加算される
      expect(totalVP, yearCrossingBadgeVP);
    });

    test('相棒バッジを獲得済みの場合は重複して付与されないこと', () async {
      final earnedBadgesRepository = container.read(
        earnedBadgesRepositoryProvider.notifier,
      );
      await earnedBadgesRepository.add(
        EarnedBadge(
          badge: AppBadge.yearEnd2026,
          earnedAt: DateTime(2026, 12, 28, 21),
        ),
      );
      await earnedBadgesRepository.add(
        EarnedBadge(
          badge: yearCrossingBadge,
          earnedAt: DateTime(2026, 12, 28, 21),
        ),
      );

      await container
          .read(yearEndEventPresenterProvider.notifier)
          .tryAwardOnMessageSent();

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );
      final totalVP = await container.read(vivaPointRepositoryProvider.future);

      expect(
        badges.where((badge) => badge.badge == yearCrossingBadge).length,
        1,
      );
      expect(totalVP, yearEndEventPhaseBadgeVP);
    });
  });

  group('YearEndEventPresenter - デバッグ用の付与', () {
    test('開催期間外でも指定した期間のバッジが付与されること', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      await container
          .read(yearEndEventPresenterProvider.notifier)
          .awardForDebug(YearEndEventPhase.newYear);

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );

      expect(badges.length, 1);
      expect(badges.first.badge, AppBadge.newYear2027);
    });
  });

  group('obtainableYearEndEventBadges', () {
    Future<void> earn(ProviderContainer container, AppBadge badge) {
      return container
          .read(earnedBadgesRepositoryProvider.notifier)
          .add(EarnedBadge(badge: badge, earnedAt: DateTime(2027)));
    }

    test('開催期間外は空を返すこと', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      expect(
        await container.read(obtainableYearEndEventBadgesProvider.future),
        isEmpty,
      );
    });

    test('年の瀬の期間は、その期間のバッジのみを返すこと', () async {
      final container = createContainer(stage: YearEndEventStage.yearEnd);
      addTearDown(container.dispose);

      expect(
        await container.read(obtainableYearEndEventBadgesProvider.future),
        <AppBadge>[AppBadge.yearEnd2026],
      );
    });

    test('獲得済みのバッジは返さないこと', () async {
      final container = createContainer(stage: YearEndEventStage.yearEnd);
      addTearDown(container.dispose);

      await earn(container, AppBadge.yearEnd2026);

      expect(
        await container.read(obtainableYearEndEventBadgesProvider.future),
        isEmpty,
      );
    });

    test('年明けの期間に年の瀬のバッジが未獲得なら、相棒バッジは返さないこと', () async {
      // 今の期間では条件を満たしようがないため、取り逃しを見せないようにする。
      final container = createContainer(stage: YearEndEventStage.newYear);
      addTearDown(container.dispose);

      expect(
        await container.read(obtainableYearEndEventBadgesProvider.future),
        <AppBadge>[AppBadge.newYear2027],
      );
    });

    test('年明けの期間に年の瀬のバッジを獲得済みなら、相棒バッジも返すこと', () async {
      final container = createContainer(stage: YearEndEventStage.newYear);
      addTearDown(container.dispose);

      await earn(container, AppBadge.yearEnd2026);

      expect(
        await container.read(obtainableYearEndEventBadgesProvider.future),
        <AppBadge>[AppBadge.newYear2027, yearCrossingBadge],
      );
    });

    test('すべて獲得済みなら空を返すこと', () async {
      final container = createContainer(stage: YearEndEventStage.newYear);
      addTearDown(container.dispose);

      await earn(container, AppBadge.yearEnd2026);
      await earn(container, AppBadge.newYear2027);
      await earn(container, yearCrossingBadge);

      expect(
        await container.read(obtainableYearEndEventBadgesProvider.future),
        isEmpty,
      );
    });
  });

  group('yearEndEventGuide', () {
    Future<void> earn(ProviderContainer container, AppBadge badge) {
      return container
          .read(earnedBadgesRepositoryProvider.notifier)
          .add(EarnedBadge(badge: badge, earnedAt: DateTime(2027)));
    }

    // 機能を有効にするまで一般ユーザーに何も出ないことを保証する回帰テスト。
    test('段階が未設定なら null を返すこと', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      expect(await container.read(yearEndEventGuideProvider.future), isNull);
    });

    test('開催後なら null を返すこと', () async {
      // 終了後は案内も予告も出さない。取り逃しを突きつけないため。
      final container = createContainer(stage: YearEndEventStage.ended);
      addTearDown(container.dispose);

      expect(await container.read(yearEndEventGuideProvider.future), isNull);
    });

    test('開催中なら、獲得できるバッジとともに開催中の案内を返すこと', () async {
      final container = createContainer(stage: YearEndEventStage.yearEnd);
      addTearDown(container.dispose);

      expect(
        await container.read(yearEndEventGuideProvider.future),
        const YearEndEventGuide.ongoing(
          obtainableBadges: [AppBadge.yearEnd2026],
        ),
      );
    });

    test('開催中でも、獲得できるバッジが残っていなければ null を返すこと', () async {
      final container = createContainer(stage: YearEndEventStage.yearEnd);
      addTearDown(container.dispose);

      await earn(container, AppBadge.yearEnd2026);

      expect(await container.read(yearEndEventGuideProvider.future), isNull);
    });

    test('開催前なら予告を返すこと', () async {
      final container = createContainer(stage: YearEndEventStage.upcoming);
      addTearDown(container.dispose);

      expect(
        await container.read(yearEndEventGuideProvider.future),
        const YearEndEventGuide.upcoming(),
      );
    });

    test('イベントのバッジを獲得済みなら、予告を返さないこと', () async {
      // 参加した人にとって「これから開催」は事実と食い違うため、予告は出さない。
      final container = createContainer(stage: YearEndEventStage.upcoming);
      addTearDown(container.dispose);

      await earn(container, AppBadge.yearEnd2026);

      expect(await container.read(yearEndEventGuideProvider.future), isNull);
    });

    test('イベント以外のバッジを獲得済みでも、予告を返すこと', () async {
      final container = createContainer(stage: YearEndEventStage.upcoming);
      addTearDown(container.dispose);

      await earn(container, AppBadge.firstLaunch);

      expect(
        await container.read(yearEndEventGuideProvider.future),
        const YearEndEventGuide.upcoming(),
      );
    });
  });

  group('hasUnreadYearEndEventGuide', () {
    Future<void> earn(ProviderContainer container, AppBadge badge) {
      return container
          .read(earnedBadgesRepositoryProvider.notifier)
          .add(EarnedBadge(badge: badge, earnedAt: DateTime(2027)));
    }

    Future<void> markAsSeen(ProviderContainer container) {
      return container
          .read(yearEndEventGuideSeenMarkerProvider.notifier)
          .markCurrentStageAsSeen();
    }

    // 機能を有効にするまでメニューに印が出ないことを保証する回帰テスト。
    test('段階が未設定なら印を出さないこと', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      expect(
        await container.read(hasUnreadYearEndEventGuideProvider.future),
        isFalse,
      );
    });

    test('開催後なら印を出さないこと', () async {
      final container = createContainer(stage: YearEndEventStage.ended);
      addTearDown(container.dispose);

      expect(
        await container.read(hasUnreadYearEndEventGuideProvider.future),
        isFalse,
      );
    });

    test('予告が表示されるなら印を出すこと', () async {
      final container = createContainer(stage: YearEndEventStage.upcoming);
      addTearDown(container.dispose);

      expect(
        await container.read(hasUnreadYearEndEventGuideProvider.future),
        isTrue,
      );
    });

    test('開催中の案内が表示されるなら印を出すこと', () async {
      final container = createContainer(stage: YearEndEventStage.yearEnd);
      addTearDown(container.dispose);

      expect(
        await container.read(hasUnreadYearEndEventGuideProvider.future),
        isTrue,
      );
    });

    test('案内が表示されない段階では、見ていなくても印を出さないこと', () async {
      // 獲得できるバッジが残っていない場合。印だけが出て、開いても何もない、
      // という食い違いを避ける。
      final container = createContainer(stage: YearEndEventStage.yearEnd);
      addTearDown(container.dispose);

      await earn(container, AppBadge.yearEnd2026);

      expect(
        await container.read(hasUnreadYearEndEventGuideProvider.future),
        isFalse,
      );
    });

    test('案内を見た後は印を出さないこと', () async {
      final container = createContainer(stage: YearEndEventStage.upcoming);
      addTearDown(container.dispose);

      await markAsSeen(container);

      expect(
        await container.read(hasUnreadYearEndEventGuideProvider.future),
        isFalse,
      );
    });

    test('見た後に段階が変われば、改めて印を出すこと', () async {
      // 予告を見た人にも、開催が始まったことには気づいてもらう。
      final upcomingContainer = createContainer(
        stage: YearEndEventStage.upcoming,
      );
      addTearDown(upcomingContainer.dispose);

      await markAsSeen(upcomingContainer);

      final yearEndContainer = createContainer(
        stage: YearEndEventStage.yearEnd,
      );
      addTearDown(yearEndContainer.dispose);

      expect(
        await yearEndContainer.read(hasUnreadYearEndEventGuideProvider.future),
        isTrue,
      );
    });
  });

  group('YearEndEventGuideSeenMarker', () {
    // 機能を有効にするまで、端末に何も書き込まないことを保証する回帰テスト。
    test('段階が未設定なら何も記録しないこと', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      await container
          .read(yearEndEventGuideSeenMarkerProvider.notifier)
          .markCurrentStageAsSeen();

      expect(
        await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        ),
        isEmpty,
      );
    });

    test('いまの段階が記録されること', () async {
      final container = createContainer(stage: YearEndEventStage.upcoming);
      addTearDown(container.dispose);

      await container
          .read(yearEndEventGuideSeenMarkerProvider.notifier)
          .markCurrentStageAsSeen();

      expect(
        await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        ),
        {YearEndEventStage.upcoming},
      );
    });
  });

  group('YearEndEventBadgeQueue', () {
    test('先頭から1件ずつ取り除けること', () {
      final container = createContainer();
      addTearDown(container.dispose);

      final queue = container.read(yearEndEventBadgeQueueProvider.notifier);
      final earnedAt = DateTime(2027);
      queue
        ..addAll([
          EarnedBadge(badge: AppBadge.newYear2027, earnedAt: earnedAt),
          EarnedBadge(badge: yearCrossingBadge, earnedAt: earnedAt),
        ])
        ..consumeFirst();

      expect(
        container
            .read(yearEndEventBadgeQueueProvider)
            .map((earnedBadge) => earnedBadge.badge)
            .toList(),
        <AppBadge>[yearCrossingBadge],
      );
    });

    test('空の状態で取り除いても例外にならないこと', () {
      final container = createContainer();
      addTearDown(container.dispose);

      container.read(yearEndEventBadgeQueueProvider.notifier).consumeFirst();

      expect(container.read(yearEndEventBadgeQueueProvider), isEmpty);
    });
  });
}
