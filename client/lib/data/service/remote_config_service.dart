import 'package:collection/collection.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:house_worker/data/model/remote_config_snapshot.dart';
import 'package:house_worker/data/model/year_end_event_stage.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'remote_config_service.g.dart';

final _logger = Logger('RemoteConfigService');

@riverpod
class UpdatedRemoteConfigKeys extends _$UpdatedRemoteConfigKeys {
  @override
  Stream<Set<String>> build() {
    return FirebaseRemoteConfig.instance.onConfigUpdated.map(
      (event) => event.updatedKeys,
    );
  }

  /// 公開済みの Remote Config を、できる限り今のセッションから有効にする。
  ///
  /// このアプリは値の取得をリアルタイム更新に任せ、次回起動で反映する方式を
  /// 採っている。しかしその方式では、アプリを入れ直した直後の初回セッションに
  /// フェッチ済みの値が 1 つも存在せず、サーバーで公開済みでも組み込みの既定値の
  /// ままになる。
  ///
  /// アカウントの引き継ぎのように、アプリを入れ直した直後のセッションで効いて
  /// いなければ意味がない設定があるため、まず取得を試みる。
  ///
  /// 取得は [_fetchTimeout] で打ち切る。起動時に待つ処理であり、通信が遅い場合に
  /// 起動そのものを止めてしまわないようにするためである。
  ///
  /// 取得と有効化を分けているのは、`timeout` が元の処理を取り消さないためである。
  /// `fetchAndActivate` を打ち切ると、起動を続けた後に取得が完了して値が有効化
  /// されうる。起動時に読んだ設定は古い値のまま、後から読む設定だけが新しい値に
  /// なり、1 つのセッションの中で食い違う。
  ///
  /// `fetch` は取得のみを行い、値を有効化しない。打ち切った後に完了しても、その値が
  /// 効くのは次回の起動からであり、セッションの途中で入れ替わることはない。
  /// 有効化は取得の成否によらず、この 1 か所で一度だけ行う。
  Future<void> ensureActivateFetchedRemoteConfigs() async {
    try {
      await FirebaseRemoteConfig.instance.fetch().timeout(_fetchTimeout);
    } on Exception catch (e) {
      // 取得できなくてもアプリは続行できる。すでに取得済みの値があればそれを
      // 使えるよう、有効化は続けて行う。
      _logger.warning('Remote Config を取得できませんでした', e);
    }

    await FirebaseRemoteConfig.instance.activate();
  }
}

/// 起動時の Remote Config の取得を打ち切るまでの時間
const _fetchTimeout = Duration(seconds: 3);

@riverpod
int? minimumBuildNumber(Ref ref) {
  final minimumBuildNumber = FirebaseRemoteConfig.instance.getInt(
    RemoteConfigParameterKey.minimumBuildNumber.name,
  );
  if (minimumBuildNumber == 0) {
    return null;
  }

  return minimumBuildNumber;
}

/// Function Calling の設定 JSON
///
/// `getString` は未設定時に空文字を返すため、空文字の場合はアプリに埋め込んだ
/// 組み込みデフォルト設定を使用する。
///
/// Firebase が初期化されていない場合（初期化に失敗した場合や、単体テストの実行時）は
/// `FirebaseRemoteConfig.instance` が例外を投げる。この設定はチャットの応答経路から
/// 参照されるため、例外を送出するとチャット自体が利用できなくなる。Firebase の
/// 初期化に失敗してもアプリを続行する方針に合わせ、空文字を返して組み込みデフォルト
/// 設定にフォールバックする。
@riverpod
String functionCallingConfigJson(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getString(
      RemoteConfigParameterKey.functionCallingConfig.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から Function Calling の設定を取得できませんでした', e);

    return '';
  }
}

/// 会話開始時に表示するサジェストの設定 JSON
///
/// `getString` は未設定時に空文字を返すため、空文字の場合はアプリに埋め込んだ
/// 組み込みデフォルト設定を使用する。
///
/// Firebase が初期化されていない場合（初期化に失敗した場合や、ウィジェットテストの
/// 実行時）は `FirebaseRemoteConfig.instance` が例外を投げる。サジェストが表示できない
/// だけでチャット画面自体が開けなくなることを避けるため、例外を捕捉して空文字を返し、
/// 組み込みデフォルト設定にフォールバックする。
@riverpod
String initialChatSuggestionsConfigJson(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getString(
      RemoteConfigParameterKey.initialChatSuggestionsConfig.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から会話開始時のサジェストの設定を取得できませんでした', e);

    return '';
  }
}

/// Production-Release Suite でデバッグ機能を表示するか否か
///
/// デフォルト値は false。`getBool` は未設定時に false を返すため、
/// Remote Config に値が設定されていない場合はデバッグ機能を表示しない。
@riverpod
bool showDebugFeatureOnProdRelease(Ref ref) {
  return FirebaseRemoteConfig.instance.getBool(
    RemoteConfigParameterKey.showDebugFeatureOnProdRelease.name,
  );
}

/// 結社公演Vol.11の称号を獲得できるか否か
///
/// デフォルト値は false。`getBool` は未設定時に false を返すため、Remote Config に
/// 値が設定されていない場合は称号を獲得できない。公演の開催期間に合わせて true に
/// 切り替えることで、会場の二次元コードが出回った後も獲得を止められるようにする。
///
/// Firebase が初期化されていない場合（初期化に失敗した場合や、単体テストの実行時）は
/// `FirebaseRemoteConfig.instance` が例外を投げる。二次元コードの読み取り経路から
/// 参照されるため、例外を送出すると読み取り自体が失敗する。Firebase の初期化に
/// 失敗してもアプリを続行する方針に合わせ、獲得できない状態にフォールバックする。
@riverpod
bool enablePlectrumConcertVol11Badge(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getBool(
      RemoteConfigParameterKey.enablePlectrumConcertVol11Badge.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から結社公演Vol.11の称号の設定を取得できませんでした', e);

    return false;
  }
}

/// 年末年始イベントの進行段階
///
/// Remote Config には [YearEndEventStage] の列挙子の名前を設定する。未設定の場合
/// (`getString` が空文字を返す場合) と、解釈できない値が設定された場合は null を
/// 返し、イベントを動かさない。パラメーターを作成し忘れた状態でリリースしても
/// イベントが始まらないようにするためである。
///
/// 期間ごとに独立したフラグを持たず 1 つの値にしているのは、開催前・年の瀬・
/// 年明け・開催後が互いに排他であり、複数が同時に有効になる状態を設定として
/// 表せないようにするためである。
///
/// 段階はこのパラメーターだけで決まり、アプリ側では日付を判定しない。端末の時刻を
/// 変えるだけで期間外に獲得できてしまうことを避けるためである。
///
/// Firebase が初期化されていない場合（初期化に失敗した場合や、単体テストの実行時）は
/// `FirebaseRemoteConfig.instance` が例外を投げる。この設定はチャットの送信経路から
/// 参照されるため、例外を送出すると会話自体が失敗する。Firebase の初期化に失敗しても
/// アプリを続行する方針に合わせ、イベントを動かさない側にフォールバックする。
@riverpod
YearEndEventStage? yearEndEventStage2026To2027(Ref ref) {
  final String rawStage;
  try {
    rawStage = FirebaseRemoteConfig.instance.getString(
      RemoteConfigParameterKey.yearEndEventStage2026To2027.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から年末年始イベントの段階を取得できませんでした', e);

    return null;
  }

  if (rawStage.isEmpty) {
    return null;
  }

  final stage = YearEndEventStage.values.firstWhereOrNull(
    (stage) => stage.name == rawStage,
  );
  if (stage == null) {
    // 誤った値でイベントが動くことは避けるが、設定ミスに気づけるよう記録は残す。
    _logger.warning('年末年始イベントの段階に未対応の値が設定されています: $rawStage');

    return null;
  }

  return stage;
}

/// アカウントの引き継ぎ機能を有効にするか否か
///
/// デフォルト値は false。`getBool` は未設定時に false を返すため、Remote Config に
/// 値が設定されていない場合は機能を提供しない。Firebase Installation ID を条件に
/// して、先に試してもらうユーザーにだけ true を配信する。
///
/// 案内の表示可否 ([enableAccountLinkGuide]) とは別のパラメーターにしている。
/// 機能だけを先に配信して動作を確かめ、問題がないと分かってから案内を出す、
/// という順序を踏めるようにするためである。1 つのパラメーターにまとめると、
/// 案内を出さずに機能だけ試すことができない。
///
/// Firebase が初期化されていない場合（初期化に失敗した場合や、単体テストの実行時）は
/// `FirebaseRemoteConfig.instance` が例外を投げる。設定画面の表示経路から参照される
/// ため、例外を送出すると設定画面自体が開けなくなる。Firebase の初期化に失敗しても
/// アプリを続行する方針に合わせ、機能を提供しない側にフォールバックする。
@riverpod
bool enableAccountLink(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getBool(
      RemoteConfigParameterKey.enableAccountLink.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config からアカウント引き継ぎ機能の設定を取得できませんでした', e);

    return false;
  }
}

/// アカウントの引き継ぎ機能の案内を表示するか否か
///
/// デフォルト値は false。`getBool` は未設定時に false を返すため、Remote Config に
/// 値が設定されていない場合は案内を表示しない。
///
/// このパラメーターだけを true にしても案内は出ない。案内から辿り着く先が
/// [enableAccountLink] で閉じていると、案内を開いても何もできないためである。
/// 両方が true の場合にのみ案内を表示する判断は、UI 層のプロバイダーで行う。
///
/// Firebase が初期化されていない場合は [enableAccountLink] と同じ理由で、案内を
/// 表示しない側にフォールバックする。
@riverpod
bool enableAccountLinkGuide(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getBool(
      RemoteConfigParameterKey.enableAccountLinkGuide.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config からアカウント引き継ぎ機能の案内の設定を取得できませんでした', e);

    return false;
  }
}

/// Remote Config の現在の状態
///
/// デバッグ画面で、アプリが実際に参照している値とその取得元を確認するために使う。
/// 値は起動時に有効化されたものであるため、公開直後の値を確認する場合はアプリの
/// 再起動が必要になる。
///
/// Firebase が初期化されていない場合は `null` を返す。デバッグ画面の他の項目まで
/// 巻き添えで表示できなくなることを避けるため、例外は送出しない。
@riverpod
RemoteConfigSnapshot? remoteConfigSnapshot(Ref ref) {
  final FirebaseRemoteConfig remoteConfig;
  try {
    remoteConfig = FirebaseRemoteConfig.instance;
  } on Exception catch (e) {
    _logger.warning('Remote Config の状態を取得できませんでした', e);

    return null;
  }

  final lastFetchState = _toFetchState(remoteConfig.lastFetchStatus);

  return RemoteConfigSnapshot(
    lastFetchState: lastFetchState,
    // 一度もフェッチしていない場合、ライブラリは日時としてエポックを返すため、
    // 日時として扱わずに「なし」を表せるよう null に読み替える
    lastFetchTime: lastFetchState == RemoteConfigFetchState.notFetchedYet
        ? null
        : remoteConfig.lastFetchTime,
    parameters: RemoteConfigParameterKey.values
        .map(
          (key) => RemoteConfigParameter(
            key: key,
            value: remoteConfig.getValue(key.name).asString(),
          ),
        )
        .toList(),
  );
}

RemoteConfigFetchState _toFetchState(RemoteConfigFetchStatus status) {
  return switch (status) {
    RemoteConfigFetchStatus.noFetchYet => RemoteConfigFetchState.notFetchedYet,
    RemoteConfigFetchStatus.success => RemoteConfigFetchState.success,
    RemoteConfigFetchStatus.failure => RemoteConfigFetchState.failure,
    RemoteConfigFetchStatus.throttle => RemoteConfigFetchState.throttled,
  };
}
