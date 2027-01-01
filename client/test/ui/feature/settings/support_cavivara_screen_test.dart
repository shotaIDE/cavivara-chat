import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/product_package.dart';
import 'package:house_worker/data/model/support_plan.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/error_report_service.dart';
import 'package:house_worker/data/service/in_app_purchase_service.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:house_worker/ui/component/vp_summary_card.dart';
import 'package:house_worker/ui/feature/settings/support_cavivara_screen.dart';
import 'package:house_worker/ui/feature/settings/support_plan_card.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/service/user_database_service_fake.dart';

// モッククラス（購入成功）
class MockInAppPurchaseService extends InAppPurchaseService {
  MockInAppPurchaseService()
    : super(errorReportService: _DummyErrorReportService());

  @override
  Future<void> purchaseProduct(ProductPackage product) async {
    // 購入成功をシミュレート
  }
}

class _DummyErrorReportService extends ErrorReportService {
  @override
  Future<void> recordError(
    dynamic exception,
    StackTrace stackTrace, {
    bool fatal = false,
  }) async {}

  @override
  Future<void> setUserId(String userId) async {}

  @override
  Future<void> clearUserId() async {}
}

// ヘルパー関数: 購入まわりをモック化した ProviderContainer を作成
//
// ユーザーの情報の蓄積先は Firebase の初期化を必要とするため、記憶上の偽物に
// 差し替える。
ProviderContainer createTestContainer({
  required UserDatabaseServiceFake userDatabaseService,
  InAppPurchaseService? inAppPurchaseService,
}) {
  return ProviderContainer(
    overrides: [
      userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
      if (inAppPurchaseService != null)
        inAppPurchaseServiceProvider.overrideWith(
          (ref) => inAppPurchaseService,
        ),
      // InAppPurchaseのパッケージリストをモック化（3つのプランを返す）
      currentPackagesProvider.overrideWith((ref) {
        return Future.value([
          const ProductPackage(
            identifier: 'test_small',
            title: 'Small Plan',
            description: 'Test small plan',
            priceString: '¥100',
            plan: SupportPlan.small,
          ),
          const ProductPackage(
            identifier: 'test_medium',
            title: 'Medium Plan',
            description: 'Test medium plan',
            priceString: '¥300',
            plan: SupportPlan.medium,
          ),
          const ProductPackage(
            identifier: 'test_large',
            title: 'Large Plan',
            description: 'Test large plan',
            priceString: '¥500',
            plan: SupportPlan.large,
          ),
        ]);
      }),
    ],
  );
}

void main() {
  group('SupportCavivaraScreen', () {
    late UserDatabaseServiceFake userDatabaseService;
    late ProviderContainer container;

    setUp(() {
      userDatabaseService = UserDatabaseServiceFake();
      container = createTestContainer(
        userDatabaseService: userDatabaseService,
      );
    });

    tearDown(() {
      container.dispose();
    });

    testWidgets('画面の基本構成要素が表示されること', (tester) async {
      // Arrange
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SupportCavivaraScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assert
      // AppBarが表示されていること
      expect(find.text('カヴィヴァラを応援'), findsOneWidget);

      // VP進捗カードが表示されていること
      expect(find.byType(VpSummaryCard), findsOneWidget);

      // 応援プランカードが3つ表示されていること
      expect(find.byType(SupportPlanCard), findsNWidgets(3));

      // 各プランのカード（タイトル）が表示されていること
      expect(find.text('Small Plan'), findsOneWidget);
      expect(find.text('Medium Plan'), findsOneWidget);
      expect(find.text('Large Plan'), findsOneWidget);
    });

    testWidgets('VP進捗情報が正しく表示されること', (tester) async {
      // Arrange - 50VPを設定
      container.dispose();
      userDatabaseService = UserDatabaseServiceFake(totalVivaPoint: 50);
      container = createTestContainer(
        userDatabaseService: userDatabaseService,
      );

      // vivaPointRepositoryの初期化を待つ
      await container.read(vivaPointRepositoryProvider.future);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SupportCavivaraScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assert
      // 累計VPが表示されていること
      expect(find.text('50 VP'), findsOneWidget);
    });

    testWidgets('注意書きテキストが表示されること', (tester) async {
      // Arrange
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SupportCavivaraScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assert
      // 注意書きが表示されていること
      expect(
        find.textContaining('応援課金では機能は追加されません'),
        findsOneWidget,
      );
    });

    testWidgets('プランカードタップ時に購入処理が開始されること', (tester) async {
      // Arrange - InAppPurchaseServiceをモック化
      container = createTestContainer(
        userDatabaseService: userDatabaseService,
        inAppPurchaseService: MockInAppPurchaseService(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SupportCavivaraScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Act - smallプランカードをタップ
      await tester.tap(find.text('Small Plan'));
      await tester.pump();

      // Assert
      // タップ可能であること（エラーにならないこと）を確認
      // 実際の購入処理はモックされたInAppPurchaseServiceで処理される
    });

    testWidgets('画面がスクロール可能であること', (tester) async {
      // Arrange
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SupportCavivaraScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assert
      // SingleChildScrollViewが存在すること
      expect(find.byType(SingleChildScrollView), findsOneWidget);
    });
  });
}
