import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/model/year_end_event_stage.dart';
import 'package:house_worker/data/repository/seen_year_end_event_guide_stages_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  group('SeenYearEndEventGuideStagesRepository', () {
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
    void recreateContainerWithStoredValues(List<String> stored) {
      container.dispose();
      SharedPreferences.setMockInitialValues({
        PreferenceKey.seenYearEndEventGuideStages2026To2027.name: stored,
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            PreferenceKey.seenYearEndEventGuideStages2026To2027.name: stored,
          });
      container = ProviderContainer();
    }

    group('初期状態', () {
      test('永続化データがない場合は空であること', () async {
        final stages = await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        );

        expect(stages, isEmpty);
      });

      test('永続化データが存在する場合は永続化された値で初期化されること', () async {
        recreateContainerWithStoredValues([
          YearEndEventStage.upcoming.name,
          YearEndEventStage.yearEnd.name,
        ]);

        final stages = await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        );

        expect(stages, {
          YearEndEventStage.upcoming,
          YearEndEventStage.yearEnd,
        });
      });

      test('解釈できない値は見ていないものとして扱われること', () async {
        recreateContainerWithStoredValues([
          'unknownStage',
          YearEndEventStage.upcoming.name,
        ]);

        final stages = await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        );

        expect(stages, {YearEndEventStage.upcoming});
      });
    });

    group('markAsSeen', () {
      test('見た段階が記録されること', () async {
        await container
            .read(seenYearEndEventGuideStagesRepositoryProvider.notifier)
            .markAsSeen(YearEndEventStage.upcoming);

        final stages = await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        );

        expect(stages, {YearEndEventStage.upcoming});
      });

      test('複数の段階を記録できること', () async {
        final repository = container.read(
          seenYearEndEventGuideStagesRepositoryProvider.notifier,
        );

        await repository.markAsSeen(YearEndEventStage.upcoming);
        await repository.markAsSeen(YearEndEventStage.yearEnd);

        final stages = await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        );

        expect(stages, {
          YearEndEventStage.upcoming,
          YearEndEventStage.yearEnd,
        });
      });

      test('同じ段階を重ねて記録しても増えないこと', () async {
        final repository = container.read(
          seenYearEndEventGuideStagesRepositoryProvider.notifier,
        );

        await repository.markAsSeen(YearEndEventStage.upcoming);
        await repository.markAsSeen(YearEndEventStage.upcoming);

        final stages = await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        );

        expect(stages, {YearEndEventStage.upcoming});
      });
    });

    group('resetForDebug', () {
      test('記録が消えること', () async {
        final repository = container.read(
          seenYearEndEventGuideStagesRepositoryProvider.notifier,
        );
        await repository.markAsSeen(YearEndEventStage.upcoming);

        await repository.resetForDebug();

        final stages = await container.read(
          seenYearEndEventGuideStagesRepositoryProvider.future,
        );

        expect(stages, isEmpty);
      });
    });
  });
}
