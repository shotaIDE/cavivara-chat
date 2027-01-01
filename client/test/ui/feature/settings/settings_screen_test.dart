import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/product_package.dart';
import 'package:house_worker/data/model/user_profile.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/data/service/firebase_installations_service.dart';
import 'package:house_worker/data/service/in_app_purchase_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:house_worker/ui/feature/settings/settings_screen.dart';

import 'package:house_worker/ui/feature/settings/support_cavivara_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../data/service/user_database_service_fake.dart';

void main() {
  group('SettingsScreen - 称号表示機能', () {
    late UserDatabaseServiceFake userDatabaseService;
    late ProviderContainer container;

    // Clipboard は実プラットフォームチャネルを経由するため、testWidgets の
    // fake-async ゾーン内では応答が返らず await Clipboard.setData / getData が
    // 永久にハングする。そのためインメモリのモックハンドラを登録する。
    Object? clipboardContents;

    setUp(() {
      userDatabaseService = UserDatabaseServiceFake();
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      clipboardContents = null;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (methodCall) async {
          switch (methodCall.method) {
            case 'Clipboard.setData':
              clipboardContents = methodCall.arguments;
              return null;
            case 'Clipboard.getData':
              return clipboardContents;
            default:
              return null;
          }
        },
      );

      // _AppVersionTile が参照する currentAppVersionProvider は
      // PackageInfo.fromPlatform() を待つため、モックしないと
      // Skeletonizer のシマーが永久に動き pumpAndSettle がタイムアウトする。
      PackageInfo.setMockInitialValues(
        appName: 'カヴィヴァラチャット',
        packageName: 'com.example.app',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          // AuthServiceとUserProfileをモック化
          currentUserProfileProvider.overrideWith((ref) {
            return Stream.value(
              const UserProfileWithGoogleAccount(
                id: 'test-id',
                displayName: 'Test User',
                email: 'test@example.com',
                photoUrl: null,
              ),
            );
          }),
          // InAppPurchaseのパッケージリストをモック化（空リストを返す）
          currentPackagesProvider.overrideWith(
            (ref) => Future.value(<ProductPackage>[]),
          ),
          // Firebase Installation ID は Firebase 未初期化の環境ではエラーになるため、
          // Skeletonizer のシマーが止まらず pumpAndSettle がタイムアウトする。
          // そのためモック化する。
          firebaseInstallationIdProvider.overrideWith(
            (ref) => Future.value('test-installation-id'),
          ),
        ],
      );
    });

    tearDown(() {
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      container.dispose();
    });

    testWidgets('称号表示タイルが表示されること', (tester) async {
      // Arrange
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assert
      // 称号表示タイルが表示されていること
      expect(find.text('応援ステータス'), findsOneWidget);
    });

    testWidgets('称号表示タイルに累計VPと現在の称号が表示されること', (tester) async {
      // Arrange - 50VPを設定
      container.dispose();
      userDatabaseService = UserDatabaseServiceFake(totalVivaPoint: 50);
      container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          currentUserProfileProvider.overrideWith((ref) {
            return Stream.value(
              const UserProfileWithGoogleAccount(
                id: 'test-id',
                displayName: 'Test User',
                email: 'test@example.com',
                photoUrl: null,
              ),
            );
          }),
          // InAppPurchaseのパッケージリストをモック化（空リストを返す）
          currentPackagesProvider.overrideWith(
            (ref) => Future.value(<ProductPackage>[]),
          ),
          // Firebase Installation ID は Firebase 未初期化の環境ではエラーになるため、
          // Skeletonizer のシマーが止まらず pumpAndSettle がタイムアウトする。
          // そのためモック化する。
          firebaseInstallationIdProvider.overrideWith(
            (ref) => Future.value('test-installation-id'),
          ),
        ],
      );

      // vivaPointRepositoryの初期化を待つ
      await container.read(vivaPointRepositoryProvider.future);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assert
      // 累計VPが表示されていること
      expect(find.textContaining('50VP'), findsOneWidget);

      // 称号名が表示されていること（50VPは"一人前ヴィヴァサポーター"）
      expect(find.textContaining('一人前ヴィヴァサポーター'), findsOneWidget);
    });

    testWidgets('称号表示タイルをタップすると応援画面に遷移すること', (tester) async {
      // Arrange
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Act - 称号表示タイルをタップ
      await tester.tap(find.text('応援ステータス'));
      await tester.pumpAndSettle();

      // Assert
      // 応援画面に遷移していること
      expect(find.text('カヴィヴァラを応援'), findsOneWidget);
      expect(find.byType(SupportCavivaraScreen), findsOneWidget);
    });

    testWidgets('0VPの場合は初心者称号が表示されること', (tester) async {
      // Arrange - 0VP（デフォルト）
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assert
      // 駆け出し称号が表示されていること
      expect(find.textContaining('駆け出しヴィヴァサポーター'), findsOneWidget);
    });

    testWidgets(
      'Install IDが表示され、コピーボタンをタップするとクリップボードにコピーされてSnackBarが表示されること',
      (tester) async {
        // Arrange
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final copyButtonFinder = find.byTooltip('Install ID をコピー');
        await tester.scrollUntilVisible(copyButtonFinder, 200);
        await tester.pumpAndSettle();

        // Assert
        // Install IDが表示されていること
        expect(find.text('Install ID: test-installation-id'), findsOneWidget);

        // Act - コピーボタンをタップ
        await tester.tap(copyButtonFinder);
        await tester.pumpAndSettle();

        // Assert
        // クリップボードにコピーされていること
        final clipboardData = await Clipboard.getData(Clipboard.kTextPlain);
        expect(clipboardData?.text, 'test-installation-id');

        // コピーした旨のSnackBarが表示されていること
        expect(find.text('Install ID をコピーしました'), findsOneWidget);

        // SnackBar の自動非表示タイマーが残っているとテスト終了時に
        // pending timer として検出されるため、時間を進めて解消する。
        await tester.pumpAndSettle(const Duration(seconds: 5));
      },
    );

    testWidgets(
      'showDebugFeatureOnProdReleaseがtrueの場合、デバッグ機能が表示されること',
      (tester) async {
        // Arrange
        container.dispose();
        container = ProviderContainer(
          overrides: [
            userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
            currentUserProfileProvider.overrideWith((ref) {
              return Stream.value(
                const UserProfileWithGoogleAccount(
                  id: 'test-id',
                  displayName: 'Test User',
                  email: 'test@example.com',
                  photoUrl: null,
                ),
              );
            }),
            currentPackagesProvider.overrideWith(
              (ref) => Future.value(<ProductPackage>[]),
            ),
            firebaseInstallationIdProvider.overrideWith(
              (ref) => Future.value('test-installation-id'),
            ),
            showDebugFeatureOnProdReleaseProvider.overrideWith((ref) => true),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Assert
        await tester.scrollUntilVisible(find.text('デバッグ画面'), 200);
        expect(find.text('デバッグ画面'), findsOneWidget);
      },
    );

    testWidgets(
      'showDebugFeatureOnProdReleaseがfalseでも、'
      'Production-Release以外ではデバッグ機能が表示されること',
      (tester) async {
        // Arrange
        // useRemoteConfigForShowDebugFeatureは
        // kReleaseMode && flavor == Flavor.prodで決まり、
        // flutter testの実行はReleaseモードではないため常にfalseになる。
        // そのため、showDebugFeatureOnProdReleaseの値に関わらずデバッグ機能は表示される。
        container.dispose();
        container = ProviderContainer(
          overrides: [
            userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
            currentUserProfileProvider.overrideWith((ref) {
              return Stream.value(
                const UserProfileWithGoogleAccount(
                  id: 'test-id',
                  displayName: 'Test User',
                  email: 'test@example.com',
                  photoUrl: null,
                ),
              );
            }),
            currentPackagesProvider.overrideWith(
              (ref) => Future.value(<ProductPackage>[]),
            ),
            firebaseInstallationIdProvider.overrideWith(
              (ref) => Future.value('test-installation-id'),
            ),
            showDebugFeatureOnProdReleaseProvider.overrideWith((ref) => false),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Assert
        await tester.scrollUntilVisible(find.text('デバッグ画面'), 200);
        expect(find.text('デバッグ画面'), findsOneWidget);
      },
    );
  });

  group('SettingsScreen - ゲストユーザーの説明機能', () {
    late UserDatabaseServiceFake userDatabaseService;
    late ProviderContainer container;

    setUp(() {
      userDatabaseService = UserDatabaseServiceFake();
      PackageInfo.setMockInitialValues(
        appName: 'カヴィヴァラチャット',
        packageName: 'com.example.app',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          currentUserProfileProvider.overrideWith((ref) {
            return Stream.value(const UserProfileAnonymous(id: 'test-id'));
          }),
          currentPackagesProvider.overrideWith(
            (ref) => Future.value(<ProductPackage>[]),
          ),
          firebaseInstallationIdProvider.overrideWith(
            (ref) => Future.value('test-installation-id'),
          ),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    testWidgets(
      'ゲストユーザーのタイルをタップすると、'
      '今後ログイン機能を実装する旨とアンインストール時の注意が表示されること',
      (tester) async {
        // Arrange
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Act - ゲストユーザーのタイルをタップ
        await tester.tap(find.text('ゲストユーザー'));
        await tester.pumpAndSettle();

        // Assert
        expect(find.text('ゲストユーザーについて'), findsOneWidget);
        expect(find.textContaining('今後追加される予定'), findsOneWidget);
        expect(find.textContaining('アンインストール'), findsOneWidget);
        expect(find.textContaining('ヴィヴァポイント'), findsOneWidget);
      },
    );

    testWidgets(
      'ゲストユーザーのタイルをタップしても、ログイン機能が表示されないこと',
      (tester) async {
        // Arrange
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Act - ゲストユーザーのタイルをタップ
        await tester.tap(find.text('ゲストユーザー'));
        await tester.pumpAndSettle();

        // Assert
        expect(find.text('Googleと連携'), findsNothing);
        expect(find.text('Appleと連携'), findsNothing);
      },
    );

    testWidgets('説明ダイアログは閉じるボタンで閉じられること', (tester) async {
      // Arrange
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ゲストユーザー'));
      await tester.pumpAndSettle();

      // Act
      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('ゲストユーザーについて'), findsNothing);
    });
  });
}
