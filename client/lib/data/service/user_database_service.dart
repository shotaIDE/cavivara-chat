import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:collection/collection.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/local_user_data.dart';
import 'package:house_worker/data/model/not_signed_in_error.dart';
import 'package:house_worker/data/model/support_history.dart';
import 'package:house_worker/data/model/support_plan.dart';
import 'package:house_worker/data/model/user_profile.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'user_database_service.g.dart';

const _usersCollectionName = 'users';
const _earnedBadgesCollectionName = 'earnedBadges';
const _supportHistoriesCollectionName = 'supportHistories';

const _createdAtFieldName = 'createdAt';
const _updatedAtFieldName = 'updatedAt';
const _signInMethodFieldName = 'signInMethod';
const _displayNameFieldName = 'displayName';
const _totalVivaPointFieldName = 'totalVivaPoint';
const _loginBonusGrantedDatesFieldName = 'loginBonusGrantedDates';
const _localDataMigratedAtFieldName = 'localDataMigratedAt';
const _earnedAtFieldName = 'earnedAt';
const _supportedAtFieldName = 'supportedAt';
const _planFieldName = 'plan';
const _earnedVivaPointFieldName = 'earnedVivaPoint';
const _totalVivaPointAfterFieldName = 'totalVivaPointAfter';

/// 端末内から引き継いだ応援履歴に付ける文書ID の接頭辞。
///
/// 引き継ぎをやり直しても同じ文書に書き込まれるよう、自動採番ではなく順番から
/// 決まるID を使う。
const _migratedSupportHistoryIdPrefix = 'local-';

@riverpod
UserDatabaseService userDatabaseService(Ref ref) {
  return UserDatabaseService();
}

/// ユーザーごとの情報を Firestore に読み書きするサービス。
///
/// 文書の構成は次の通りである。
///
/// ```text
/// users/{ユーザーID}
///   createdAt, updatedAt, signInMethod, displayName,
///   totalVivaPoint, loginBonusGrantedDates, localDataMigratedAt
///   earnedBadges/{バッジの名前}
///     earnedAt
///   supportHistories/{自動採番ID}
///     supportedAt, plan, earnedVivaPoint, totalVivaPointAfter
/// ```
///
/// 書き込みはいずれも、同じ内容を繰り返し適用しても結果の変わらない操作
/// (`FieldValue.increment`、`FieldValue.arrayUnion`、決まったID への `set`) で
/// 行い、トランザクションは使わない。トランザクションはサーバーと通信できないと
/// 完了しないため、公演会場のように電波の届きにくい場所で二次元コードの読み取りや
/// VPの加算を受け付けられなくなる。追記の操作であれば、通信が回復した時点で
/// まとめて反映される。
class UserDatabaseService {
  final _logger = Logger('UserDatabaseService');

  /// サインイン中のユーザーの文書を用意する。
  ///
  /// まだ端末内のデータを引き継いでいない場合は、[localData] の内容を書き移す。
  /// 引き継ぎ済みか否かは、ユーザーの文書の [_localDataMigratedAtFieldName] の
  /// 有無で判断する。「文書があるか否か」では判断しない。引き継ぎに失敗した後で
  /// VPが加算されると、加算の書き込みによって文書だけが先にできてしまい、
  /// 引き継ぐべきデータが取り残されるためである。
  ///
  /// 判断のための読み出しはサーバーからのみ行う。通信できない場合は何もせず、
  /// 次回の起動で改めて試す。端末内に残っている古い内容をもとに引き継ぐと、
  /// 別の端末で引き継ぎ済みであっても、もう一度引き継いでしまう。
  ///
  /// 引き継ぎは一括書き込みで行うため、途中まで適用された状態にはならない。
  /// そのため、失敗して次回の起動でやり直しても、VPが二重に加算されることはない。
  Future<void> setUpCurrentUser({required LocalUserData localData}) async {
    final user = firebase_auth.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw NotSignedInError();
    }

    final profile = UserProfile.fromFirebaseAuthUser(user);
    final document = _getUserDocument(user.uid);

    final snapshot = await document.get(
      const GetOptions(source: Source.server),
    );

    final hasMigrated = snapshot.data()?[_localDataMigratedAtFieldName] != null;
    if (hasMigrated) {
      await document.set(_buildProfileData(profile), SetOptions(merge: true));

      return;
    }

    await _migrateLocalData(
      document,
      profile: profile,
      localData: localData,
      isNewUser: !snapshot.exists,
    );
  }

  /// 累計VPを取得する。
  Future<int> getTotalVivaPoint() async {
    final snapshot = await _currentUserDocument.get();
    final value = snapshot.data()?[_totalVivaPointFieldName];

    return (value as num?)?.toInt() ?? 0;
  }

  /// 累計VPを加算する。
  ///
  /// 現在値の読み出しを挟まないため、別々の契機から同時に加算されても、いずれの
  /// 加算も失われない。
  Future<void> addTotalVivaPoint(int delta) async {
    await _currentUserDocument.set(<String, dynamic>{
      _totalVivaPointFieldName: FieldValue.increment(delta),
      _updatedAtFieldName: FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// 累計VPを指定の値にする。
  Future<void> setTotalVivaPoint(int point) async {
    await _currentUserDocument.set(<String, dynamic>{
      _totalVivaPointFieldName: point,
      _updatedAtFieldName: FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// ログインボーナスを付与した日付の一覧を取得する。
  Future<List<DateTime>> getLoginBonusGrantedDates() async {
    final snapshot = await _currentUserDocument.get();
    final values = snapshot.data()?[_loginBonusGrantedDatesFieldName];
    if (values is! List) {
      return const [];
    }

    return values
        .whereType<String>()
        .map(_parseDate)
        .whereType<DateTime>()
        .toList(growable: false);
  }

  /// ログインボーナスを付与した日付を追加する。
  ///
  /// 日付は時刻を落とした形で持つため、同じ日を重ねて追加しても増えない。
  Future<void> addLoginBonusGrantedDate(DateTime date) async {
    await _currentUserDocument.set(<String, dynamic>{
      _loginBonusGrantedDatesFieldName: FieldValue.arrayUnion(<String>[
        _formatDate(date),
      ]),
      _updatedAtFieldName: FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// ログインボーナスを付与した日付の一覧を消す。
  Future<void> clearLoginBonusGrantedDates() async {
    await _currentUserDocument.set(<String, dynamic>{
      _loginBonusGrantedDatesFieldName: <String>[],
      _updatedAtFieldName: FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// 獲得済みバッジの一覧を、獲得した順に新しいものから取得する。
  ///
  /// 知らない名前のバッジは読み飛ばす。古い版のアプリが、後から増えたバッジを
  /// 読んだ場合に、一覧全体が読めなくなることを避けるためである。
  Future<List<EarnedBadge>> getEarnedBadges() async {
    final snapshot = await _currentUserEarnedBadges
        .orderBy(_earnedAtFieldName, descending: true)
        .get();

    return snapshot.docs
        .map(_toEarnedBadge)
        .whereType<EarnedBadge>()
        .toList(growable: false);
  }

  /// 獲得済みバッジを追加する。
  ///
  /// 文書ID をバッジの名前とするため、同じバッジが二重に積まれることはない。
  Future<void> addEarnedBadge(EarnedBadge badge) async {
    await _currentUserEarnedBadges.doc(badge.badge.name).set(<String, dynamic>{
      _earnedAtFieldName: Timestamp.fromDate(badge.earnedAt),
    });
  }

  /// 獲得済みバッジの一覧を消す。
  Future<void> clearEarnedBadges() async {
    await _deleteAllDocuments(_currentUserEarnedBadges);
  }

  /// 応援履歴の一覧を、応援した順に新しいものから取得する。
  Future<List<SupportHistory>> getSupportHistories() async {
    final snapshot = await _currentUserSupportHistories
        .orderBy(_supportedAtFieldName, descending: true)
        .get();

    return snapshot.docs
        .map(_toSupportHistory)
        .whereType<SupportHistory>()
        .toList(growable: false);
  }

  /// 応援履歴を追加する。
  Future<void> addSupportHistory(SupportHistory history) async {
    await _currentUserSupportHistories.add(_buildSupportHistoryData(history));
  }

  /// 応援履歴の一覧を消す。
  Future<void> clearSupportHistories() async {
    await _deleteAllDocuments(_currentUserSupportHistories);
  }

  DocumentReference<Map<String, dynamic>> get _currentUserDocument {
    final userId = firebase_auth.FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) {
      throw NotSignedInError();
    }

    return _getUserDocument(userId);
  }

  CollectionReference<Map<String, dynamic>> get _currentUserEarnedBadges =>
      _currentUserDocument.collection(_earnedBadgesCollectionName);

  CollectionReference<Map<String, dynamic>> get _currentUserSupportHistories =>
      _currentUserDocument.collection(_supportHistoriesCollectionName);

  DocumentReference<Map<String, dynamic>> _getUserDocument(String userId) {
    return FirebaseFirestore.instance
        .collection(_usersCollectionName)
        .doc(userId);
  }

  /// 端末内のデータをユーザーの文書に書き移す。
  ///
  /// VPは加算で書く。引き継ぎの前にVPが加算されていた場合に、その分を消して
  /// しまわないようにするためである。一括書き込みはすべてが適用されるか、
  /// まったく適用されないかのいずれかであり、やり直しても二重には加算されない。
  Future<void> _migrateLocalData(
    DocumentReference<Map<String, dynamic>> document, {
    required UserProfile profile,
    required LocalUserData localData,
    required bool isNewUser,
  }) async {
    final batch = FirebaseFirestore.instance.batch();

    final userData = <String, dynamic>{
      ..._buildProfileData(profile),
      _localDataMigratedAtFieldName: FieldValue.serverTimestamp(),
      if (isNewUser) _createdAtFieldName: FieldValue.serverTimestamp(),
      if (localData.totalVivaPoint != 0)
        _totalVivaPointFieldName: FieldValue.increment(
          localData.totalVivaPoint,
        ),
      if (localData.loginBonusGrantedDates.isNotEmpty)
        _loginBonusGrantedDatesFieldName: FieldValue.arrayUnion(
          localData.loginBonusGrantedDates
              .map(_formatDate)
              .toList(growable: false),
        ),
    };

    batch.set(document, userData, SetOptions(merge: true));

    final earnedBadges = document.collection(_earnedBadgesCollectionName);
    for (final badge in localData.earnedBadges) {
      batch.set(earnedBadges.doc(badge.badge.name), <String, dynamic>{
        _earnedAtFieldName: Timestamp.fromDate(badge.earnedAt),
      });
    }

    final supportHistories = document.collection(
      _supportHistoriesCollectionName,
    );
    localData.supportHistories.forEachIndexed((index, history) {
      batch.set(
        supportHistories.doc('$_migratedSupportHistoryIdPrefix$index'),
        _buildSupportHistoryData(history),
      );
    });

    await batch.commit();

    if (localData.isEmpty) {
      _logger.info('Created the user document. new user = $isNewUser');

      return;
    }

    _logger.info(
      'Migrated the local data to the user document. '
      'viva point = ${localData.totalVivaPoint}, '
      'badges = ${localData.earnedBadges.length}, '
      'support histories = ${localData.supportHistories.length}, '
      'login bonus dates = ${localData.loginBonusGrantedDates.length}',
    );
  }

  Map<String, dynamic> _buildProfileData(UserProfile profile) {
    final String signInMethod;
    final String? displayName;
    switch (profile) {
      case UserProfileWithGoogleAccount():
        signInMethod = 'google';
        displayName = profile.displayName;
      case UserProfileWithAppleAccount():
        signInMethod = 'apple';
        displayName = profile.displayName;
      case UserProfileAnonymous():
        signInMethod = 'anonymous';
        displayName = null;
    }

    return <String, dynamic>{
      _signInMethodFieldName: signInMethod,
      _displayNameFieldName: displayName,
      _updatedAtFieldName: FieldValue.serverTimestamp(),
    };
  }

  Map<String, dynamic> _buildSupportHistoryData(SupportHistory history) {
    return <String, dynamic>{
      _supportedAtFieldName: Timestamp.fromDate(history.timestamp),
      _planFieldName: history.plan.name,
      _earnedVivaPointFieldName: history.earnedVP,
      _totalVivaPointAfterFieldName: history.totalVPAfter,
    };
  }

  EarnedBadge? _toEarnedBadge(
    QueryDocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final badge = AppBadge.values.firstWhereOrNull(
      (badge) => badge.name == snapshot.id,
    );
    if (badge == null) {
      _logger.warning('Found an unknown badge: ${snapshot.id}');

      return null;
    }

    final earnedAt = snapshot.data()[_earnedAtFieldName];
    if (earnedAt is! Timestamp) {
      return null;
    }

    return EarnedBadge(badge: badge, earnedAt: earnedAt.toDate());
  }

  SupportHistory? _toSupportHistory(
    QueryDocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();

    final plan = SupportPlan.values.firstWhereOrNull(
      (plan) => plan.name == data[_planFieldName],
    );
    final supportedAt = data[_supportedAtFieldName];
    if (plan == null || supportedAt is! Timestamp) {
      _logger.warning('Found an unknown support history: ${snapshot.id}');

      return null;
    }

    return SupportHistory(
      timestamp: supportedAt.toDate(),
      plan: plan,
      earnedVP: (data[_earnedVivaPointFieldName] as num?)?.toInt() ?? 0,
      totalVPAfter: (data[_totalVivaPointAfterFieldName] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> _deleteAllDocuments(
    CollectionReference<Map<String, dynamic>> collection,
  ) async {
    final snapshot = await collection.get();
    if (snapshot.docs.isEmpty) {
      return;
    }

    final batch = FirebaseFirestore.instance.batch();
    for (final document in snapshot.docs) {
      batch.delete(document.reference);
    }

    await batch.commit();
  }

  /// 日付を `yyyy-MM-dd` の形にする。
  ///
  /// 時刻を持たせると、同じ日でも値が食い違い、重複を取り除けなくなる。
  String _formatDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');

    return '${date.year.toString().padLeft(4, '0')}-$month-$day';
  }

  DateTime? _parseDate(String value) {
    final parsed = DateTime.tryParse(value);
    if (parsed == null) {
      return null;
    }

    return DateTime(parsed.year, parsed.month, parsed.day);
  }
}
