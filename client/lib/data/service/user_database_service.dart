import 'dart:async';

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
import 'package:house_worker/data/service/error_report_service.dart';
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
const _migratedVivaPointsFieldName = 'migratedVivaPoints';
const _loginBonusGrantedDatesFieldName = 'loginBonusGrantedDates';
const _localDataMigratedAtFieldName = 'localDataMigratedAt';
const _earnedAtFieldName = 'earnedAt';
const _supportedAtFieldName = 'supportedAt';
const _planFieldName = 'plan';
const _earnedVivaPointFieldName = 'earnedVivaPoint';
const _totalVivaPointAfterFieldName = 'totalVivaPointAfter';

/// 端末内から引き継いだ応援履歴に付ける文書ID の接頭辞。
///
/// 引き継ぎをやり直しても同じ文書に書き込まれるよう、自動採番ではなく引き継ぎ元と
/// 並び順から決まるID を使う。引き継ぎ元の識別子を含めるのは、同じアカウントを
/// 複数の端末で使った場合に、後から引き継いだ端末が先の端末の履歴を上書きして
/// しまわないようにするためである。
const _migratedSupportHistoryIdPrefix = 'local-';

/// 1回の一括書き込みに含める書き込みの数の上限。
///
/// Firestore の一括書き込みは 500 件までであるため、それを超えないようにする。
/// 超えると、引き継ぎ全体が拒まれる。
const _maxWritesPerBatch = 400;

@riverpod
UserDatabaseService userDatabaseService(Ref ref) {
  return UserDatabaseService(
    errorReportService: ref.watch(errorReportServiceProvider),
  );
}

/// ユーザーごとの情報を Firestore に読み書きするサービス。
///
/// 文書の構成は次の通りである。
///
/// ```text
/// users/{ユーザーID}
///   createdAt, updatedAt, signInMethod, displayName,
///   totalVivaPoint, migratedVivaPoint, loginBonusGrantedDates,
///   localDataMigratedAt
///   earnedBadges/{バッジの名前}
///     earnedAt
///   supportHistories/{自動採番ID}
///     supportedAt, plan, earnedVivaPoint, totalVivaPointAfter
/// ```
///
/// ## 書き込みはサーバーの応答を待たない
///
/// Firestore の書き込みは、端末内の控えにはすぐ反映される一方、返される Future は
/// サーバーが受け取るまで完了しない。待ってしまうと、公演会場のように電波の
/// 届きにくい場所で、二次元コードの読み取りやVPの加算が返らなくなる。続けて行う
/// はずの加算が始まらないまま終了されると、バッジだけが残ってVPが失われる。
///
/// そのため、書き込みは端末内の控えに積んだ時点で完了として扱い、サーバーへの
/// 反映は Firestore に任せる。失敗した場合は記録のみ行う。
///
/// ## 書き込みは追記で行う
///
/// 書き込みは追記の操作 (`FieldValue.increment`、`FieldValue.arrayUnion`、
/// 文書の追加) で行う。現在値の読み出しを挟まないため、別々の契機から同時に
/// 書き込んでも失われない。積んだ書き込みは Firestore が一度だけ反映するため、
/// 通信の再試行やアプリの再起動をまたいでも二重にはならない。
///
/// ## こちらからやり直すのは引き継ぎだけ
///
/// こちら側の判断でやり直しうるのは、端末内データの引き継ぎだけである。そのため
/// 引き継ぎは、繰り返し適用しても結果の変わらない操作だけで組み立てている
/// (引き継ぎ元ごとの項目への絶対値の `set`、決まった文書ID への `set`、
/// `arrayUnion`)。`FieldValue.increment` は二度適用すると二重に積まれるため、
/// 引き継ぎには使わない。
///
/// トランザクションは通信できないと完了しないため使わない。
class UserDatabaseService {
  UserDatabaseService({required this._errorReportService});
  final ErrorReportService _errorReportService;
  final _logger = Logger('UserDatabaseService');

  /// サインイン中のユーザーの文書を用意する。
  ///
  /// [migratesLocalData] が true の場合は、端末内に残っている [localData] を
  /// 書き移す。引き継ぎ済みか否かは端末ごとに記録する。Firestore 側の印で
  /// 判断すると、旧データを持たない端末が先に使われた場合に印だけが付き、後から
  /// 旧データを持つ端末を使っても引き継がれなくなる。
  ///
  /// 引き継ぎ済みの場合に限らず、引き継ぎを安全に行えないと呼び出し元が判断した
  /// 場合にも false となる。その場合はプロフィールの書き込みだけを行う。
  ///
  /// 引き継ぎの書き込みは、繰り返し適用しても結果が変わらない形で行う。
  /// 端末内から引き継いだVPは [_migratedVivaPointsFieldName] に、引き継ぎ元ごとに
  /// 絶対値で持たせ、アプリで獲得したVPとは分けている。加算で書くと、やり直した
  /// ときに二重に積まれてしまうためである。
  ///
  /// 引き継ぎの書き込みがサーバーに受け入れられたか否かを返す。呼び出し元は、
  /// 受け入れられた場合にのみ引き継ぎ済みとして記録する。積んだ時点で記録すると、
  /// 書き込みが拒まれた場合に、次回以降も引き継がれないまま終わってしまう。
  /// 待たずに返したい場合は、返された Future を待たなければよい。
  Future<bool> setUpCurrentUser({
    required LocalUserData localData,
    required bool migratesLocalData,
    required String importId,
  }) {
    final user = firebase_auth.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw NotSignedInError();
    }

    final profile = UserProfile.fromFirebaseAuthUser(user);
    final document = _getUserDocument(user.uid);

    if (!migratesLocalData) {
      _queueWrite(
        document.set(_buildProfileData(profile), SetOptions(merge: true)),
        description: 'プロフィールの書き込み',
      );

      return Future.value(true);
    }

    // 文書を作った日時は、アカウントが作られた日時をそのまま使う。読み出しを
    // 挟まずに決められ、同じアカウントを別の端末で使っても同じ値になる。
    return _migrateLocalData(
      document,
      profile: profile,
      createdAt: user.metadata.creationTime ?? DateTime.now(),
      localData: localData,
      importId: importId,
    );
  }

  /// 累計VPを取得する。
  Future<int> getTotalVivaPoint() async {
    final snapshot = await _currentUserDocument.get();

    return _toTotalVivaPoint(snapshot.data());
  }

  /// 累計VPを加算し、加算後の累計VPを返す。
  ///
  /// 現在値の読み出しを挟まないため、別々の契機から同時に加算されても、いずれの
  /// 加算も失われない。
  ///
  /// 加算後の累計VPは端末内の控えから読み直す。控えには、他の端末で加算されて
  /// 同期済みの分も含まれるため、手元で足し合わせるよりも実際の値に近くなる。
  /// 読み出せなかった場合は null を返し、呼び出し元の計算に委ねる。
  Future<int?> addTotalVivaPoint(int delta) {
    final document = _currentUserDocument;

    _queueWrite(
      document.set(<String, dynamic>{
        _totalVivaPointFieldName: FieldValue.increment(delta),
        _updatedAtFieldName: FieldValue.serverTimestamp(),
      }, SetOptions(merge: true)),
      description: 'VPの加算',
    );

    return _readTotalVivaPointFromCache(document);
  }

  /// 累計VPを指定の値にする。
  ///
  /// 端末内から引き継いだ分も含めて指定の値になるよう、引き継いだ分は消す。
  void setTotalVivaPoint(int point) {
    _queueWrite(
      _currentUserDocument.set(<String, dynamic>{
        _totalVivaPointFieldName: point,
        _migratedVivaPointsFieldName: FieldValue.delete(),
        _updatedAtFieldName: FieldValue.serverTimestamp(),
      }, SetOptions(merge: true)),
      description: 'VPの設定',
    );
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
  void addLoginBonusGrantedDate(DateTime date) {
    _queueWrite(
      _currentUserDocument.set(<String, dynamic>{
        _loginBonusGrantedDatesFieldName: FieldValue.arrayUnion(<String>[
          _formatDate(date),
        ]),
        _updatedAtFieldName: FieldValue.serverTimestamp(),
      }, SetOptions(merge: true)),
      description: 'ログインボーナスの付与日の追加',
    );
  }

  /// ログインボーナスを付与した日付の一覧を消す。
  void clearLoginBonusGrantedDates() {
    _queueWrite(
      _currentUserDocument.set(<String, dynamic>{
        _loginBonusGrantedDatesFieldName: <String>[],
        _updatedAtFieldName: FieldValue.serverTimestamp(),
      }, SetOptions(merge: true)),
      description: 'ログインボーナスの付与日の消去',
    );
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
  void addEarnedBadge(EarnedBadge badge) {
    _queueWrite(
      _currentUserEarnedBadges.doc(badge.badge.name).set(<String, dynamic>{
        _earnedAtFieldName: Timestamp.fromDate(badge.earnedAt),
      }),
      description: 'バッジの追加',
    );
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
  void addSupportHistory(SupportHistory history) {
    _queueWrite(
      _currentUserSupportHistories.add(_buildSupportHistoryData(history)),
      description: '応援履歴の追加',
    );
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

  /// 書き込みを積む。
  ///
  /// サーバーへの反映は待たない。失敗した場合のみ記録する。
  void _queueWrite(Future<void> write, {required String description}) {
    unawaited(
      write.then<void>(
        (_) {},
        onError: (Object e, StackTrace stack) {
          _logger.warning('$descriptionに失敗しました', e);

          unawaited(_errorReportService.recordError(e, stack));
        },
      ),
    );
  }

  /// 端末内の控えから累計VPを読み出す。
  ///
  /// 控えに文書がない場合は読み出せないため、null を返す。
  Future<int?> _readTotalVivaPointFromCache(
    DocumentReference<Map<String, dynamic>> document,
  ) async {
    try {
      final snapshot = await document.get(
        const GetOptions(source: Source.cache),
      );

      return _toTotalVivaPoint(snapshot.data());
    } on Exception catch (e) {
      _logger.warning('端末内の控えから累計VPを読み出せませんでした', e);

      return null;
    }
  }

  /// 端末内のデータをユーザーの文書に書き移す。
  ///
  /// 書き込みはいずれも、繰り返し適用しても結果が変わらない形で行う。そのため、
  /// 一括書き込みを分けても、途中で失敗してやり直しても、二重には積まれない。
  ///
  /// - 端末内から引き継いだVP: 引き継いだ分だけを持つ項目へ絶対値で書く
  /// - ログインボーナスの付与日: `arrayUnion` で重複を取り除く
  /// - 獲得済みバッジ: バッジの名前を文書ID とする
  /// - 応援履歴: 並び順から決まる文書ID とする
  Future<bool> _migrateLocalData(
    DocumentReference<Map<String, dynamic>> document, {
    required UserProfile profile,
    required DateTime createdAt,
    required LocalUserData localData,
    required String importId,
  }) async {
    final earnedBadges = document.collection(_earnedBadgesCollectionName);
    final supportHistories = document.collection(
      _supportHistoriesCollectionName,
    );

    final writes = <void Function(WriteBatch)>[
      for (final badge in localData.earnedBadges)
        (batch) =>
            batch.set(earnedBadges.doc(badge.badge.name), <String, dynamic>{
              _earnedAtFieldName: Timestamp.fromDate(badge.earnedAt),
            }),
      ...localData.supportHistories.mapIndexed(
        (index, history) =>
            (WriteBatch batch) => batch.set(
              supportHistories.doc(
                '$_migratedSupportHistoryIdPrefix$importId-$index',
              ),
              _buildSupportHistoryData(history),
            ),
      ),
      (batch) => batch.set(document, <String, dynamic>{
        ..._buildProfileData(profile),
        _createdAtFieldName: Timestamp.fromDate(createdAt),
        _localDataMigratedAtFieldName: FieldValue.serverTimestamp(),
        if (localData.totalVivaPoint != 0)
          _migratedVivaPointsFieldName: <String, dynamic>{
            importId: localData.totalVivaPoint,
          },
        if (localData.loginBonusGrantedDates.isNotEmpty)
          _loginBonusGrantedDatesFieldName: FieldValue.arrayUnion(
            localData.loginBonusGrantedDates
                .map(_formatDate)
                .toList(growable: false),
          ),
      }, SetOptions(merge: true)),
    ];

    final commits = <Future<void>>[];
    for (final chunk in writes.slices(_maxWritesPerBatch)) {
      final batch = FirebaseFirestore.instance.batch();
      for (final write in chunk) {
        write(batch);
      }

      commits.add(batch.commit());
    }

    if (localData.isEmpty) {
      _logger.info('Created the user document.');
    } else {
      _logger.info(
        'Migrating the local data to the user document. '
        'import ID = $importId, '
        'viva point = ${localData.totalVivaPoint}, '
        'badges = ${localData.earnedBadges.length}, '
        'support histories = ${localData.supportHistories.length}, '
        'login bonus dates = ${localData.loginBonusGrantedDates.length}',
      );
    }

    try {
      await Future.wait(commits);
    } on Object catch (e, stack) {
      _logger.warning('端末内のデータの引き継ぎに失敗しました', e);

      unawaited(_errorReportService.recordError(e, stack));

      return false;
    }

    return true;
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

  /// 累計VPを求める。
  ///
  /// アプリで獲得した分と、端末内から引き継いだ分の合計である。引き継いだ分は
  /// 引き継ぎ元ごとに分けて持っているため、すべて足し合わせる。
  int _toTotalVivaPoint(Map<String, dynamic>? data) {
    final earned = (data?[_totalVivaPointFieldName] as num?)?.toInt() ?? 0;

    final migrated = data?[_migratedVivaPointsFieldName];
    if (migrated is! Map) {
      return earned;
    }

    return migrated.values.whereType<num>().fold<int>(
      earned,
      (total, point) => total + point.toInt(),
    );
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

    for (final chunk in snapshot.docs.slices(_maxWritesPerBatch)) {
      final batch = FirebaseFirestore.instance.batch();
      for (final document in chunk) {
        batch.delete(document.reference);
      }

      _queueWrite(batch.commit(), description: '一覧の消去');
    }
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
