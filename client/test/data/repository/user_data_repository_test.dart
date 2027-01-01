import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/model/support_history.dart';
import 'package:house_worker/data/model/support_plan.dart';
import 'package:house_worker/data/repository/user_data_repository.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../service/user_database_service_fake.dart';

/// 待ち合わせていない処理が終わるまでイベントループを回す。
///
/// 引き継ぎ済みの記録は、起動を待たせないよう待ち合わせずに行われる。
Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// 指定したキーの読み書きが失敗する [PreferenceService]。
class _FailingPreferenceService implements PreferenceService {
  _FailingPreferenceService(
    this._failingKey, {
    this.failsGet = false,
    this.failsSet = false,
  });

  final PreferenceKey _failingKey;
  final bool failsGet;
  final bool failsSet;
  final PreferenceService _delegate = PreferenceService();

  @override
  Future<void> setString(PreferenceKey key, {required String value}) async {
    if (key == _failingKey && failsSet) {
      throw Exception('書き込みに失敗しました');
    }

    await _delegate.setString(key, value: value);
  }

  @override
  Future<String?> getString(PreferenceKey key) {
    if (key == _failingKey && failsGet) {
      throw Exception('読み出しに失敗しました');
    }

    return _delegate.getString(key);
  }

  @override
  Future<bool?> getBool(PreferenceKey key) => _delegate.getBool(key);

  @override
  Future<void> setBool(PreferenceKey key, {required bool value}) =>
      _delegate.setBool(key, value: value);

  @override
  Future<int?> getInt(PreferenceKey key) => _delegate.getInt(key);

  @override
  Future<void> setInt(PreferenceKey key, {required int value}) =>
      _delegate.setInt(key, value: value);

  @override
  Future<List<String>?> getStringList(PreferenceKey key) =>
      _delegate.getStringList(key);

  @override
  Future<void> setStringList(
    PreferenceKey key, {
    required List<String> value,
  }) => _delegate.setStringList(key, value: value);

  @override
  Future<void> remove(PreferenceKey key) => _delegate.remove(key);
}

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

      test('引き継ぎが受け入れられるまで、引き継ぎ済みとして記録しないこと', () async {
        container.dispose();
        setUpLocalData({PreferenceKey.totalVivaPoint.name: 42});
        userDatabaseService = UserDatabaseServiceFake()
          ..acceptsMigration = false;
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();
        await _settle();

        // 記録してしまうと、次回以降も引き継がれないまま終わってしまう。
        expect(
          await SharedPreferencesAsync().getBool(
            PreferenceKey.localUserDataMigrated.name,
          ),
          isNot(true),
        );
      });

      test('引き継ぎが受け入れられたら、引き継ぎ済みとして記録すること', () async {
        container.dispose();
        setUpLocalData({PreferenceKey.totalVivaPoint.name: 42});
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();
        await _settle();

        expect(
          await SharedPreferencesAsync().getBool(
            PreferenceKey.localUserDataMigrated.name,
          ),
          isTrue,
        );
      });

      test('引き継ぎ元の識別子が、やり直しても変わらないこと', () async {
        container.dispose();
        setUpLocalData({PreferenceKey.totalVivaPoint.name: 42});
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();
        final firstImportId = userDatabaseService.migratedImportId;

        // 端末ごとに決まる識別子であるため、やり直しても同じ文書へ書き込まれる。
        container.dispose();
        userDatabaseService = UserDatabaseServiceFake();
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(firstImportId, isNotNull);
        expect(userDatabaseService.migratedImportId, firstImportId);
      });

      test('旧データのない端末が、すでに引き継がれたVPを消さないこと', () async {
        container.dispose();
        setUpLocalData({});
        // 別の端末から引き継がれたVPがある状態にする。
        userDatabaseService = UserDatabaseServiceFake()
          ..migratedVivaPoints['other-device'] = 42;
        container = createContainer();

        await container.read(userDataRepositoryProvider).setUpCurrentUser();

        expect(await userDatabaseService.getTotalVivaPoint(), 42);
      });

      test('引き継ぎ元の識別子を記録できない場合は、引き継がないこと', () async {
        container.dispose();
        setUpLocalData({PreferenceKey.totalVivaPoint.name: 42});
        container = ProviderContainer(
          overrides: [
            userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
            preferenceServiceProvider.overrideWithValue(
              _FailingPreferenceService(
                PreferenceKey.localUserDataImportId,
                failsSet: true,
              ),
            ),
          ],
        );

        await container.read(userDataRepositoryProvider).setUpCurrentUser();
        await _settle();

        // その場限りの識別子で進めると、次回やり直した際に別の識別子で同じVPが
        // 積まれ、合計が増えてしまう。見送って次回の起動で改めて試みる。
        expect(userDatabaseService.migratedLocalData, isNull);
        expect(await userDatabaseService.getTotalVivaPoint(), 0);
        expect(
          await SharedPreferencesAsync().getBool(
            PreferenceKey.localUserDataMigrated.name,
          ),
          isNot(true),
        );
      });

      test('記録済みの引き継ぎ元の識別子を読み出せない場合は、引き継がないこと', () async {
        container.dispose();
        setUpLocalData({
          PreferenceKey.totalVivaPoint.name: 42,
          PreferenceKey.localUserDataImportId.name: 'already-stored-id',
        });
        container = ProviderContainer(
          overrides: [
            userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
            preferenceServiceProvider.overrideWithValue(
              _FailingPreferenceService(
                PreferenceKey.localUserDataImportId,
                failsGet: true,
              ),
            ),
          ],
        );

        await container.read(userDataRepositoryProvider).setUpCurrentUser();
        await _settle();

        // 読み出せないだけで、すでに記録されている可能性がある。作り直すと、
        // 前回の引き継ぎとは別の識別子になり、二重に積まれてしまう。
        expect(userDatabaseService.migratedLocalData, isNull);
        expect(await userDatabaseService.getTotalVivaPoint(), 0);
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
