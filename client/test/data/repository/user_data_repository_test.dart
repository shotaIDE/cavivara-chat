import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/model/support_history.dart';
import 'package:house_worker/data/model/support_plan.dart';
import 'package:house_worker/data/repository/user_data_repository.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../service/user_database_service_fake.dart';

void main() {
  group('UserDataRepository', () {
    late UserDatabaseServiceFake userDatabaseService;
    late ProviderContainer container;

    /// Firestore に移す前の版が端末内に書き込んでいた形式で値を用意する。
    void setUpLocalData(Map<String, Object> values) {
      SharedPreferences.setMockInitialValues(values);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData(values);
    }

    ProviderContainer createContainer() {
      return ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
        ],
      );
    }

    setUp(() {
      setUpLocalData({});
      userDatabaseService = UserDatabaseServiceFake();
      container = createContainer();
    });

    tearDown(() {
      container.dispose();
    });

    group('端末内データの引き継ぎ', () {
      test('端末内に何もない場合は、空の内容で文書が用意されること', () async {
        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(userDatabaseService.migratedLocalData, isNotNull);
        expect(userDatabaseService.migratedLocalData!.isEmpty, isTrue);
      });

      test('端末内のVPとログインボーナスの付与日が引き継がれること', () async {
        container.dispose();
        setUpLocalData({
          PreferenceKey.totalVivaPoint.name: 42,
          PreferenceKey.loginBonusGrantedDates.name: [
            DateTime(2026, 6, 19).toIso8601String(),
            DateTime(2026, 6, 20).toIso8601String(),
          ],
        });
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(await userDatabaseService.getTotalVivaPoint(), 42);
        expect(
          await userDatabaseService.getLoginBonusGrantedDates(),
          equals([DateTime(2026, 6, 19), DateTime(2026, 6, 20)]),
        );
      });

      test('端末内の獲得済みバッジと応援履歴が引き継がれること', () async {
        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );
        final history = SupportHistory(
          timestamp: DateTime(2026, 6, 28, 12),
          plan: SupportPlan.medium,
          earnedVP: 4,
          totalVPAfter: 4,
        );

        container.dispose();
        setUpLocalData({
          PreferenceKey.earnedBadgeList.name: jsonEncode([badge.toJson()]),
          PreferenceKey.supportHistoryList.name: jsonEncode([
            history.toJson(),
          ]),
        });
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(await userDatabaseService.getEarnedBadges(), equals([badge]));
        expect(
          await userDatabaseService.getSupportHistories(),
          equals([history]),
        );
      });

      test('壊れた内容は、その項目だけ諦めて残りが引き継がれること', () async {
        container.dispose();
        setUpLocalData({
          PreferenceKey.totalVivaPoint.name: 7,
          PreferenceKey.earnedBadgeList.name: 'これはJSONではない',
        });
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(await userDatabaseService.getTotalVivaPoint(), 7);
        expect(await userDatabaseService.getEarnedBadges(), isEmpty);
      });

      test('引き継いだ後も端末内のデータは残ること', () async {
        container.dispose();
        setUpLocalData({PreferenceKey.totalVivaPoint.name: 42});
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        // 控えとして残す。二度目の引き継ぎは蓄積先の印で防ぐ。
        expect(
          await SharedPreferencesAsync().getInt(
            PreferenceKey.totalVivaPoint.name,
          ),
          42,
        );
      });

      test('引き継ぎより前に獲得していたVPが失われないこと', () async {
        container.dispose();
        setUpLocalData({PreferenceKey.totalVivaPoint.name: 42});
        // 引き継ぎに先立って、アプリでVPを獲得していた状態にする。
        userDatabaseService = UserDatabaseServiceFake(totalVivaPoint: 5);
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        // 引き継いだ分は別に持たせるため、獲得済みの分を上書きしない。
        expect(await userDatabaseService.getTotalVivaPoint(), 47);
      });

      test('引き継ぎ済みとして記録されている場合は、引き継がれないこと', () async {
        container.dispose();
        setUpLocalData({
          PreferenceKey.totalVivaPoint.name: 42,
          PreferenceKey.localUserDataMigrated.name: true,
        });
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(userDatabaseService.migratedLocalData, isNull);
        expect(await userDatabaseService.getTotalVivaPoint(), 0);
      });

      test('読み取れない項目があっても、残りの項目は引き継がれること', () async {
        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );

        container.dispose();
        setUpLocalData({
          PreferenceKey.earnedBadgeList.name: jsonEncode([
            {'badge': 'これは知らないバッジ', 'earnedAt': 'これは日時ではない'},
            badge.toJson(),
          ]),
        });
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(await userDatabaseService.getEarnedBadges(), equals([badge]));
      });

      test('二度呼ばれても、VPが二重に引き継がれないこと', () async {
        container.dispose();
        setUpLocalData({PreferenceKey.totalVivaPoint.name: 42});
        container = createContainer();

        final repository = container.read(userDataRepositoryProvider);
        await repository.setUpCurrentUser();
        await repository.setUpCurrentUser();

        expect(await userDatabaseService.getTotalVivaPoint(), 42);
      });
    });
  });
}
