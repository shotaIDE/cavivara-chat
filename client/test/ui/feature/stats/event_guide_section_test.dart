import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/year_end_event_guide.dart';
import 'package:house_worker/data/model/year_end_event_stage.dart';
import 'package:house_worker/data/repository/seen_year_end_event_guide_stages_repository.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:house_worker/ui/feature/stats/event_guide_section.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  group('EventGuideSection', () {
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();

      // Remote Config は Firebase の初期化を必要とするため、値を上書きする。
      container = ProviderContainer(
        overrides: [
          yearEndEventStage2026To2027Provider.overrideWith(
            (_) => YearEndEventStage.upcoming,
          ),
          yearEndEventGuideProvider.overrideWith(
            (_) => const YearEndEventGuide.upcoming(),
          ),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    /// 業績画面と同じく、スクロールする内容の中に案内を置いた画面を作る。
    ///
    /// [spaceAboveGuide] は案内より上に積む高さ。画面の高さ (既定で 600) を超える
    /// 値を指定すると、案内は構築されたまま画面外に置かれる。
    ///
    /// 画面外でも必ず構築される状態を作るため、項目を遅延構築しない
    /// [SingleChildScrollView] を使う。業績画面の [ListView] も、画面外の
    /// キャッシュ領域にある項目は同じく構築される。
    Widget createScreen({required double spaceAboveGuide}) {
      return UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(height: spaceAboveGuide),
                  EventGuideSection(onTalk: () {}),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Future<Set<YearEndEventStage>> readSeenStages() {
      return container.read(
        seenYearEndEventGuideStagesRepositoryProvider.future,
      );
    }

    testWidgets('画面に表示されたら、見たものとして記録されること', (tester) async {
      await tester.pumpWidget(createScreen(spaceAboveGuide: 0));
      await tester.pumpAndSettle();

      expect(await readSeenStages(), {YearEndEventStage.upcoming});
    });

    testWidgets('画面外で構築されただけでは、見たものとして記録されないこと', (tester) async {
      // 業績画面の ListView は、画面外のキャッシュ領域にある項目も構築する。
      // 構築されただけで記録すると、読めていない案内の印が消えてしまう。
      await tester.pumpWidget(createScreen(spaceAboveGuide: 700));
      await tester.pumpAndSettle();

      // 画面外に置かれていながら構築されている、という前提を確かめる
      expect(find.byType(EventGuideSection), findsOneWidget);
      expect(await readSeenStages(), isEmpty);
    });

    testWidgets('別の画面が上に重なっている間は、見たものとして記録されないこと', (tester) async {
      // 案内の読み込みが終わる前に別の画面へ移ると、この画面は組み立てられたまま
      // 残り、案内が描かれる。読まれていないため、戻るまでは記録しない。
      final guideCompleter = Completer<YearEndEventGuide?>();
      container.dispose();
      container = ProviderContainer(
        overrides: [
          yearEndEventStage2026To2027Provider.overrideWith(
            (_) => YearEndEventStage.upcoming,
          ),
          yearEndEventGuideProvider.overrideWith((_) => guideCompleter.future),
        ],
      );

      await tester.pumpWidget(createScreen(spaceAboveGuide: 0));
      await tester.pump();

      final navigator =
          Navigator.of(tester.element(find.byType(EventGuideSection)))..push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('別の画面')),
            ),
          );
      await tester.pumpAndSettle();

      guideCompleter.complete(const YearEndEventGuide.upcoming());
      await tester.pumpAndSettle();

      expect(await readSeenStages(), isEmpty);

      // 戻れば読める状態になるため、改めて判定して記録する
      navigator.pop();
      await tester.pumpAndSettle();

      expect(await readSeenStages(), {YearEndEventStage.upcoming});
    });

    testWidgets('スクロールして表示されたら、見たものとして記録されること', (tester) async {
      await tester.pumpWidget(createScreen(spaceAboveGuide: 700));
      await tester.pumpAndSettle();

      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();

      expect(await readSeenStages(), {YearEndEventStage.upcoming});
    });
  });
}
