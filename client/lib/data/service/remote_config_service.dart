import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:house_worker/data/model/remote_config_snapshot.dart';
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

  Future<void> ensureActivateFetchedRemoteConfigs() async {
    await FirebaseRemoteConfig.instance.activate();
  }
}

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

/// 年末年始イベントの年の瀬の期間を開催中か否か
///
/// デフォルト値は false。`getBool` は未設定時に false を返すため、Remote Config に
/// 値が設定されていない場合は期間外として扱う。このフラグが true である期間を
/// 年の瀬の期間とみなし、アプリ側では日付を判定しない。端末の時刻を変えるだけで
/// 期間外に獲得できてしまうことを避けるためである。
///
/// Firebase が初期化されていない場合（初期化に失敗した場合や、単体テストの実行時）は
/// `FirebaseRemoteConfig.instance` が例外を投げる。この設定はチャットの送信経路から
/// 参照されるため、例外を送出すると会話自体が失敗する。Firebase の初期化に失敗しても
/// アプリを続行する方針に合わせ、期間外にフォールバックする。
@riverpod
bool enableYearEndEvent2026(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getBool(
      RemoteConfigParameterKey.enableYearEndEvent2026.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から年末年始イベント（年の瀬）の設定を取得できませんでした', e);

    return false;
  }
}

/// 年末年始イベントの年明けの期間を開催中か否か
///
/// 扱いは [enableYearEndEvent2026] と同じ。
@riverpod
bool enableNewYearEvent2027(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getBool(
      RemoteConfigParameterKey.enableNewYearEvent2027.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から年末年始イベント（年明け）の設定を取得できませんでした', e);

    return false;
  }
}

/// 年末年始イベントの案内をアプリ内に表示するか否か
///
/// デフォルト値は false。開催を制御するフラグとは独立させ、バッジの付与を
/// 始めてから案内を出すまでの間を運用で調整できるようにする。案内の文言や
/// 見た目を確かめてから公開したい場合にも、開催そのものを止めずに済む。
///
/// 扱いは [enableYearEndEvent2026] と同じく、取得できない場合は表示しない側に
/// フォールバックする。
@riverpod
bool enableYearEndEventGuide2026To2027(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getBool(
      RemoteConfigParameterKey.enableYearEndEventGuide2026To2027.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から年末年始イベントの案内の設定を取得できませんでした', e);

    return false;
  }
}

/// 年末年始イベントの開催前の予告をアプリ内に表示するか否か
///
/// デフォルト値は false。開催を制御するフラグとも、開催中の案内を制御するフラグとも
/// 独立させる。開催の前に予告だけを出す期間を運用でつくれるようにするためである。
///
/// 扱いは [enableYearEndEvent2026] と同じく、取得できない場合は表示しない側に
/// フォールバックする。
@riverpod
bool enableYearEndEventPreview2026To2027(Ref ref) {
  try {
    return FirebaseRemoteConfig.instance.getBool(
      RemoteConfigParameterKey.enableYearEndEventPreview2026To2027.name,
    );
  } on Exception catch (e) {
    _logger.warning('Remote Config から年末年始イベントの予告の設定を取得できませんでした', e);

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
