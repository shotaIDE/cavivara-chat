# 年末年始イベント「年越しの留守番」の技術設計書

## 目的

年末年始イベントの技術的な設計概要を示す。要件は [年末年始イベント 要件定義書](/doc/requirement/year-end-and-new-year-event.md) に記載する。

## 前提とする既存の仕組み

本イベントは、以下の既存の仕組みをそのまま再利用する。新しい概念は導入しない。

| 仕組み                 | 実体                                                                                      | 本イベントでの使い方                   |
| ---------------------- | ----------------------------------------------------------------------------------------- | -------------------------------------- |
| バッジ種別             | [app_badge.dart](/client/lib/data/model/app_badge.dart) の `AppBadge`                      | 列挙子を 3 つ追加する                  |
| バッジの永続化         | [earned_badges_repository.dart](/client/lib/data/repository/earned_badges_repository.dart) | 変更なし。`add` を呼ぶのみ             |
| バッジの表示属性       | [app_badge_extension.dart](/client/lib/ui/component/app_badge_extension.dart)              | 各 `switch` に分岐を追加する           |
| VP の加算              | [viva_point_repository.dart](/client/lib/data/repository/viva_point_repository.dart)       | 変更なし。`addPoint` を呼ぶのみ        |
| 獲得の有効・無効の制御 | Remote Config の `enablePlectrumConcertVol11Badge` と同じ方式                               | 同種のフラグを 2 つ追加する            |
| 獲得時の祝福表示       | [badge_acquired_dialog.dart](/client/lib/ui/feature/stats/badge_acquired_dialog.dart)      | 変更なし。そのまま表示する             |
| ログインボーナス       | [home_presenter.dart](/client/lib/ui/feature/home/home_presenter.dart) の `AwardDailyLoginBonus` | 付与 VP をフラグで切り替える     |
| 獲得 VP の通知         | [heads_up_notification_presenter.dart](/client/lib/ui/component/heads_up_notification_presenter.dart) | 既存の通知に判別用のフィールドを追加する |
| サジェストの差し替え   | Remote Config の `initialChatSuggestionsConfig`                                             | 運用のみ。コード変更なし               |

## 設計方針

### 文言は固定文字列として実装し、AI の生成に委ねない

要件定義書の「配慮方針」は、年末年始に働いている人を疎外しないことを必須要件としている。これを守るうえで重要なのは、**イベントの文言がすべてアプリに固定で持つ文字列であり、AI の生成結果に依存しないこと**である。

本イベントはカヴィヴァラさんのプロンプト ([cavivara_profiles_data.dart](/client/lib/data/model/cavivara_profiles_data.dart)) を変更しない。会話の内容は従来どおりユーザーの入力に対する応答であり、イベントが「休んでいる前提」の話題を切り出すことはない。レビューと検証の対象は、以下の固定文言に限られる。

- `AppBadgeExtension` の `displayName` / `description`
- ログインボーナス通知の見出し
- Remote Config に設定するサジェストの文言

このうち、サジェストのみアプリ外 (Remote Config) で変更できるため、**配信前に文言のレビューを行う運用**とする。

### イベント期間は Remote Config のフラグで表現し、アプリで日付を判定しない

アプリ内に `12/26〜12/31` のような日付を持たせず、Remote Config のフラグが `true` である期間をイベント期間とみなす。理由は以下のとおり。

1. **端末時刻の改変に左右されない。** 日付で判定すると、端末の時刻を変えるだけで期間外でもバッジが獲得できてしまう。
2. **リリースが遅れても開催できる。** 日付を埋め込むと、ストア審査の遅延でその日付を過ぎた場合にイベント自体が成立しなくなる。年の瀬の期間に間に合わなかった場合に、年明けの期間のみで開催する判断もできる。
3. **期間を後から延ばせる。** 配慮方針として「数日しか開けない人でも間に合う長さ」を求めているため、開催後に期間を延長したくなった場合にアプリの更新を要しないことには実利がある。
4. **既存の前例に従える。** 結社公演 Vol.11 のバッジがすでに同じ方式を採っており、実装・運用の両方で一貫する。
5. **テストしやすい。** 既存コードは `DateTime.now()` を直接呼んでおり日付を固定できない。日付依存のロジックを持ち込まなければ、この制約を回避できる。

この方針の代償として、開催・終了の切り替えは厳密な時刻では行えない (後述の「運用上の注意」を参照)。

### 2 つの期間は 1 つの列挙型で表し、付与ロジックを共通化する

年の瀬と年明けは、付与するバッジと参照するフラグが違うだけで、判定の流れは同一である。期間ごとに別々のプレゼンターを書くと同じ処理が二重になるため、開催中の期間を表す列挙型を 1 つ用意し、付与ロジックは 1 本に集約する。

### バッジ付与はメッセージ送信処理から呼び出す

`ChatMessages.sendMessage` は、すでに `hasEverSentMessageRepository.markAsSent()` を `unawaited` で呼んでいる。本イベントのバッジ付与も同じ位置から同じ形で呼び出し、送信処理の流れを既存と揃える。

チャットメッセージの一覧を監視して送信を検知する方法もあるが、ストリーミング中の更新で何度も発火するため採らない。

### ログイン日数を参照しない

配慮方針により、連続ログインや複数日ログインを獲得条件にしない。そのため、ログインボーナスの付与日を記録している [login_bonus_granted_dates_repository.dart](/client/lib/data/repository/login_bonus_granted_dates_repository.dart) をバッジの判定には一切参照しない。期間中のログインボーナス増量も、既存の「1 日 1 回」の判定を変えずに付与 VP だけを切り替える。

## トランクベース開発での安全性

本リポジトリはトランクベース開発であり、`main` にマージした変更はいつリリースされてもおかしくない。そのため本イベントは、**機能を ON にするまで一般ユーザーへの影響がゼロである**ことを必須条件とする。未完成の状態で `main` に入っても、リリースされても、誰にも見えない状態を保つ。

### フラグ OFF 時の挙動

変更するすべての箇所について、Remote Config のフラグが `false` のときの挙動を以下に定める。

| 変更箇所 | フラグ OFF 時の挙動 |
| --- | --- |
| `AppBadge` への列挙子の追加 | 業績画面は獲得済みバッジのみを表示するため、未獲得の列挙子は画面に現れない |
| `AppBadgeExtension` の分岐の追加 | 追加した分岐は呼ばれない |
| `YearEndEventPhase` の追加 | どこからも参照されない |
| Remote Config のパラメーター追加 | `getBool` は未設定時に `false` を返す |
| `currentYearEndEventPhase` | `null` を返す |
| `YearEndEventPresenter.tryAwardOnMessageSent` | 冒頭で早期リターンし、バッジにも VP にも書き込まない |
| `YearEndEventBadgeQueue` | 書き込む経路が付与処理しかないため、空のまま |
| `obtainableYearEndEventBadges` | 開催期間を `null` と判定するため空を返す |
| `yearEndEventGuideBadges` | 案内の公開フラグも既定で `false` のため空を返す。ドロワーの印も業績画面の案内も表示されない |
| `dailyLoginBonusVP` | 従来の付与量 (1VP) を返す |
| `ChatMessages.sendMessage` からの呼び出し | 上記により実質的に何もしない。`unawaited` のため送信処理も遅延しない |
| 会話画面のダイアログ監視 | 状態が空リストのままのため、ダイアログは表示されない |
| ログインボーナス | 従来どおり 1VP。通知の見出しも従来の「ログインボーナス」 |
| デバッグ画面のタイル | Production-Release ではデバッグ画面自体が `showDebugFeatureOnProdRelease` で隠れる ([settings_screen.dart](/client/lib/ui/feature/settings/settings_screen.dart)、[app_feature.dart](/client/lib/data/definition/app_feature.dart)) |
| サジェストの差し替え | `initialChatSuggestionsConfig` は独立したパラメーターであり、差し替えない限り従来の文言のまま |

### Remote Config に値を作成していなくても安全であること

アプリは `setDefaults` を呼んでいないため、Remote Config の既定値はライブラリの型既定値 (`getBool` は `false`) となる。したがって、**Firebase コンソールに該当のパラメーターを作成する前にリリースしても、イベントは開始されない**。パラメーターの作成忘れが「意図せぬ開始」につながることはない。

### フラグの判定を単一の関門に集約する

イベント機能のすべての経路が `currentYearEndEventPhase` を通る設計とし、`enableYearEndEvent2026` / `enableNewYearEvent2027` をプレゼンターや UI から直接読まない。

これにより、「ON にするまで無影響である」ことをレビューで確認すべき箇所が 1 箇所に収まる。判定を各所に散らすと、追加した経路の 1 つだけフラグを見落とす、という事故が起こりうる。

### フラグ OFF の回帰テストを必須とする

「ON にするまで無影響」を目視のレビューだけに委ねず、テストで固定する。以下はイベント機能の受入テストではなく、**一般ユーザーへの無影響を保証する回帰テスト**として扱う。

- 両方のフラグが `false` のとき、`tryAwardOnMessageSent` を呼んでも `EarnedBadgesRepository` と `VivaPointRepository` のいずれにも書き込みが発生しないこと
- 両方のフラグが `false` のとき、ログインボーナスが 1VP であり、通知の `isYearEndEvent` が `false` であること

### 段階的なマージ順序

以下の単位で分割し、各プルリクエストが単独で `main` にマージでき、その時点でリリースされても一般ユーザーに影響しない状態を保つ。

| # | 内容 | 単独でリリースされた場合 |
| --- | --- | --- |
| 1 | `AppBadge` の列挙子と `AppBadgeExtension` の分岐、その単体テスト | 付与経路がないため、誰も獲得できず画面にも現れない |
| 2 | Remote Config のパラメーター、取得プロバイダー、`YearEndEventPhase`、`currentYearEndEventPhase`、その単体テスト | 値を読むだけで何も起こさない |
| 3 | `YearEndEventPresenter` と `sendMessage` からの呼び出し、その単体テスト (OFF 時の回帰テストを含む) | フラグが `false` のため早期リターンする |
| 4 | 会話画面でのダイアログの逐次表示 | 状態が空のためダイアログが出ない |
| 5 | ログインボーナスの増量と通知文言の切り替え、その単体テスト | フラグが `false` のため従来どおり |
| 6 | デバッグ画面のタイル | Production-Release では非表示 |

3 がマージされ 4 が未マージの時点でフラグを `true` にすると、バッジは付与されるが祝福が表示されない。**フラグを `true` にしてよいのは、1 から 6 のすべてがマージされ、実機でバッジの獲得とダイアログの表示を確認した後**である。この前提は告知の手順とも一致する ([告知設計書](/doc/promotion/year-end-and-new-year-event.md) の「Remote Config のフラグを立ててから投稿する」を参照)。

### ロールバック

不具合が見つかった場合は、Remote Config のフラグを `false` に戻すことで以後の付与を止められる。アプリの緊急リリースは不要である。

ただし、**すでに付与されたバッジと VP は取り消せない**。バッジと VP は端末内に保存されており、サーバーから回収する手段がないためである。付与量の誤りは事後に修正できないため、VP の定数は `true` にする前に必ず確認する。

### フラグ名に年を含める

`enableYearEndEvent2026` / `enableNewYearEvent2027` のように年を含め、**翌年以降のイベントで同じキーを使い回さない**。使い回すと、本年版のアプリを使い続けているユーザーに対して翌年のフラグ操作が作用し、意図しないタイミングでバッジが配られる。

## 変更内容

### 1. バッジ種別の追加

**配置**: `client/lib/data/model/app_badge.dart`

```dart
enum AppBadge {
  firstLaunch,
  plectrumConcertVol11,

  /// 年末年始イベントの年の瀬の期間の会話で獲得できるバッジ
  yearEnd2026,

  /// 年末年始イベントの年明けの期間の会話で獲得できるバッジ
  newYear2027,

  /// 年末年始イベントの両方の期間に参加すると獲得できるバッジ
  yearCrossing2026To2027,
}
```

**重要**: 期間限定のバッジであっても、列挙子は将来にわたって削除しない。`EarnedBadge` は列挙子の名前を文字列として永続化しており、列挙子を消すと、そのバッジを獲得済みのユーザーで `EarnedBadge.fromJson` が失敗し、獲得済みバッジの一覧全体が読めなくなるためである。

### 2. バッジの表示属性の追加

**配置**: `client/lib/ui/component/app_badge_extension.dart`

`displayName` / `icon` / `gradientColors` / `imagePath` / `description` の 5 つの `switch` 式すべてに分岐を追加する。網羅性チェックがあるため、追加漏れはコンパイルエラーで検出できる。

```dart
// displayName
AppBadge.yearEnd2026 => '年の瀬の寄り道',
AppBadge.newYear2027 => '年明けの一声',
AppBadge.yearCrossing2026To2027 => 'ゆく年くる年の相棒',

// icon
AppBadge.yearEnd2026 => Icons.local_cafe,
AppBadge.newYear2027 => Icons.waving_hand,
AppBadge.yearCrossing2026To2027 => Icons.handshake,

// gradientColors
AppBadge.yearEnd2026 => const [
  Color(0xFF5C6BC0), // 藍
  Color(0xFF303F9F),
  Color(0xFF1A237E), // 紺
],
AppBadge.newYear2027 => const [
  Color(0xFFFFE082), // 金
  Color(0xFFFFA726),
  Color(0xFFE64A19), // 朱
],
AppBadge.yearCrossing2026To2027 => const [
  Color(0xFFFFF59D),
  Color(0xFFE6B422), // 金
  Color(0xFFB8860B),
],

// imagePath: いずれも画像は用意せずアイコンで表現する
AppBadge.yearEnd2026 => null,
AppBadge.newYear2027 => null,
AppBadge.yearCrossing2026To2027 => null,

// description
AppBadge.yearEnd2026 => '年の瀬に、留守番中のカヴィヴァラさんに顔を出しました。',
AppBadge.newYear2027 => '年が明けて、カヴィヴァラさんに最初の一声をかけました。',
AppBadge.yearCrossing2026To2027 => '年をまたいで、カヴィヴァラさんのそばにいました。',
```

文言はいずれも、カヴィヴァラさんの側を「留守番をしている者」として描き、ユーザーの側を「顔を出した者」として描く。ユーザーの労働・勤勉さ・過ごし方に言及する語は使わない。

### 3. 開催中の期間を表すモデル (新規)

**配置**: `client/lib/data/model/year_end_event_phase.dart`

```dart
/// 年末年始イベントの開催期間の区分
enum YearEndEventPhase {
  /// 年の瀬の期間
  yearEnd,

  /// 年明けの期間
  newYear,
}
```

UI 層に依存しない純粋な列挙型とし、付与するバッジと VP の対応は、UI 層ではなく付与ロジック側で解決する。

### 4. Remote Config パラメーターの追加

**配置**: `client/lib/data/model/remote_config_snapshot.dart`

```dart
enum RemoteConfigParameterKey {
  // ...
  enableYearEndEvent2026,
  enableNewYearEvent2027,
  enableYearEndEventGuide2026To2027,
}
```

デバッグ画面の一覧はこの列挙子を走査して作られるため、追加するだけで反映される。

**配置**: `client/lib/data/service/remote_config_service.dart`

`enablePlectrumConcertVol11Badge` と同じ形で、2 つの取得用プロバイダーを追加する。Firebase が初期化されていない場合 (初期化失敗時や単体テスト実行時) は例外になるため、捕捉して「期間外」にフォールバックする。

```dart
/// 年末年始イベントの年の瀬の期間を開催中か否か
///
/// デフォルト値は false。`getBool` は未設定時に false を返すため、Remote Config に
/// 値が設定されていない場合は期間外として扱う。このフラグが true である期間を
/// 年の瀬の期間とみなし、アプリ側では日付を判定しない。
@riverpod
bool enableYearEndEvent2026(Ref ref) { /* ... */ }

/// 年末年始イベントの年明けの期間を開催中か否か
@riverpod
bool enableNewYearEvent2027(Ref ref) { /* ... */ }

/// 年末年始イベントの案内をアプリ内に表示するか否か
///
/// 開催を制御するフラグとは独立させ、バッジの付与を始めてから案内を出すまでの
/// 間を運用で調整できるようにする。
@riverpod
bool enableYearEndEventGuide2026To2027(Ref ref) { /* ... */ }
```

### 5. 開催中の期間を解決するプロバイダー (新規)

**配置**: `client/lib/ui/feature/home/year_end_event_presenter.dart`

```dart
/// 現在開催中の年末年始イベントの期間を返すプロバイダー。
///
/// どちらの期間も開催していない場合は null を返す。運用ミスで両方のフラグが
/// true になった場合は、より後の期間である年明けを優先する。年をまたいだ後に
/// 年の瀬のバッジを配ることになる事態を避けるためである。
@riverpod
YearEndEventPhase? currentYearEndEventPhase(Ref ref) {
  if (ref.watch(enableNewYearEvent2027Provider)) {
    return YearEndEventPhase.newYear;
  }
  if (ref.watch(enableYearEndEvent2026Provider)) {
    return YearEndEventPhase.yearEnd;
  }

  return null;
}
```

### 6. 祝福の待ち行列と付与のプレゼンター (新規)

**配置**: `client/lib/ui/feature/home/year_end_event_presenter.dart`

付与の責務と、祝福の表示待ちを保持する責務を別のプロバイダーに分ける。付与を行う
プレゼンターは、付与の途中でリポジトリが破棄されないよう `earnedBadgesRepository` と
`vivaPointRepository` を監視する必要があるが、監視するとリポジトリの更新 (= バッジの
追加) で自身が再構築される。両方の責務を 1 つのプロバイダーに持たせると、**バッジを
追加した瞬間に待ち行列が初期値に戻り、祝福が表示されなくなる**。

```dart
/// 各期間のバッジ獲得時に付与するVP
const yearEndEventPhaseBadgeVP = 3;

/// 年をまたいで両方の期間に参加した場合に付与するVP
const yearCrossingBadgeVP = 9;

/// 獲得した年末年始イベントのバッジのうち、まだ祝福を表示していないもの。
///
/// 表示前にプロバイダーが破棄されると祝福が失われるため、自動破棄しない。
@Riverpod(keepAlive: true)
class YearEndEventBadgeQueue extends _$YearEndEventBadgeQueue {
  @override
  List<EarnedBadge> build() => const [];

  void addAll(List<EarnedBadge> badges) { /* ... */ }

  void consumeFirst() { /* ... */ }
}

/// 年末年始イベントのバッジ付与を担うプレゼンター。
@riverpod
class YearEndEventPresenter extends _$YearEndEventPresenter {
  @override
  void build() {
    // 付与処理の途中（await後）にリポジトリが破棄されないよう、依存関係として
    // 監視し、このプロバイダーの生存期間中はリポジトリを保持する。
    ref
      ..watch(earnedBadgesRepositoryProvider)
      ..watch(vivaPointRepositoryProvider);
  }

  /// メッセージ送信を契機にバッジの獲得条件を判定し、満たしていれば付与する。
  Future<void> tryAwardOnMessageSent() async { /* ... */ }

  /// 開催状況によらず、指定した期間のバッジ付与を実行する (デバッグ用)。
  Future<void> awardForDebug(YearEndEventPhase phase) { /* ... */ }
}
```

`tryAwardOnMessageSent` の処理順序は `CodeScannerPresenter.handleScannedValue` に合わせる。

1. `currentYearEndEventPhase` が `null` なら何もしない
2. 付与処理が実行中であれば何もしない (連続送信による二重付与の防止)
3. `await` をまたぐ前に、`ref` から必要な `Future` と `notifier` を同期的にすべて取得する
4. 獲得済みバッジにその期間のバッジが含まれていれば、以降の処理を行わない
5. 期間のバッジを追加し、`yearEndEventPhaseBadgeVP` を加算する
6. 今回の付与で両期間のバッジが揃い、かつ相棒バッジが未獲得であれば、相棒バッジを追加し `yearCrossingBadgeVP` を加算する
7. 付与したバッジを獲得順に待ち行列へ積む

`awardForDebug` は 1 を飛ばして同じ処理を行う。本番の経路は必ず 1 を通るため、デバッグ用の
入口を設けてもフラグによる制御は損なわれない。

期間とバッジの対応は、UI 層の表示属性ではなく付与ロジックの関心事のため、このファイル内の
private なヘルパーで解決する。

### 7. メッセージ送信処理からの呼び出し

**配置**: `client/lib/ui/feature/home/home_presenter.dart`

カヴィヴァラさんの返答が読めなくならないよう、ダイアログの契機となる付与処理は、AI の応答ストリームを受け切った後に呼ぶ。送信自体を遅らせないため `unawaited` で呼び出す。

```dart
if (!hasError) {
  updateAiMessage(/* ... */);

  // サジェストを保存
  // ...

  unawaited(
    ref.read(yearEndEventPresenterProvider.notifier).tryAwardOnMessageSent(),
  );
}
```

### 8. 獲得ダイアログの表示 (会話画面)

**配置**: `client/lib/ui/feature/home/home_screen.dart`

`yearEndEventBadgeQueue` を `listenManual` で監視し、待ち行列が空でなければ先頭から
順に `BadgeAcquiredDialog` を表示する。初回起動バッジのダイアログを表示している既存の
実装 (`awardFirstLaunchBadge` の監視) と同じ構造にする。

- 重ねて表示しないよう、表示中かどうかを示すフラグを `State` に持たせる
- 表示の前に待ち行列から取り除く。画面遷移などで表示できなかったバッジが残り続けることを避けるため
- 会話画面が最前面でない場合は表示しない。デバッグ画面から付与した場合は、そちらが自身で待ち行列を消化する

### 9. ログインボーナスの増量

**配置**: `client/lib/ui/feature/home/home_presenter.dart`

```dart
/// ログインボーナスで付与するVP
const _dailyLoginBonusVP = 1;

/// 年末年始イベント期間中のログインボーナスで付与するVP
const _yearEndEventDailyLoginBonusVP = 2;
```

付与量は専用のプロバイダーに切り出し、同期的に検証できるようにする。

```dart
/// 当日のログインボーナスで付与するVP
///
/// 年末年始イベントの期間中は増量する。期間外は従来どおりの付与量に戻る。
@riverpod
int dailyLoginBonusVP(Ref ref) {
  final phase = ref.watch(currentYearEndEventPhaseProvider);

  return phase == null ? _dailyLoginBonusVP : _yearEndEventDailyLoginBonusVP;
}
```

`AwardDailyLoginBonus._tryAwardDailyLoginBonus` では、`await` より前に付与量と通知の種別を読む。1 日 1 回という既存の判定ロジックには手を入れない。連続ログインの判定は追加しない。

### 10. 通知文言の切り替え

**配置**: `client/lib/ui/component/heads_up_notification_presenter.dart`

既存の `dailyLoginBonus` に判別用のフィールドを追加する。新しい状態を増やすと、オーバーレイ側の `when` の分岐が増えて同じ見た目の実装が重複するため、フィールドの追加にとどめる。

```dart
const factory HeadsUpNotificationState.dailyLoginBonus({
  required int earnedVP,
  @Default(false) bool isYearEndEvent,
}) = _DailyLoginBonus;
```

**配置**: `client/lib/ui/component/heads_up_notification_overlay.dart`

`_DailyLoginBonusNotificationBody` で、見出しを `ログインボーナス` / `年越しボーナス` に切り替える。

### 11. アプリ内でイベントに気づく導線 (新規)

**配置**: `client/lib/ui/feature/home/year_end_event_presenter.dart`

いま獲得できるバッジを返すプロバイダーと、それを案内に出してよいかを判断するプロバイダーを追加する。導線の表示可否はすべて後者が空かどうかで決まるため、「何を見せてよいか」の判断が 1 箇所に集まり、ドロワーの印だけが出るといった食い違いが起きない。

```dart
/// 開催中の期間に、これから獲得できる年末年始イベントのバッジ。
///
/// 相棒のバッジは、もう一方の期間のバッジをすでに獲得している場合にのみ含める。
/// 今の期間では条件を満たしようがないユーザーに「獲得できないもの」を見せると、
/// 取り逃しを突きつけることになるためである。
@riverpod
Future<List<AppBadge>> obtainableYearEndEventBadges(Ref ref) async { /* ... */ }

/// アプリ内の案内に表示する、これから獲得できるバッジ。
///
/// 案内の公開が有効化されていない場合は、開催中であっても空を返す。
@riverpod
Future<List<AppBadge>> yearEndEventGuideBadges(Ref ref) async {
  if (!ref.watch(enableYearEndEventGuide2026To2027Provider)) {
    return const [];
  }

  return ref.watch(obtainableYearEndEventBadgesProvider.future);
}
```

案内の公開をイベントの開催と分けているのは、バッジの付与を始めてから案内を出すまでの間を運用で調整できるようにするためである。文言や見た目を確かめてから公開したい場合に、開催そのものを止める必要がない。

**配置**: `client/lib/ui/feature/stats/ongoing_event_section.dart` (新規)

業績画面に表示する案内。イベント名、獲得できるバッジ、会話画面への導線を持つ。空の場合は `SizedBox.shrink()` を返す。非表示のときに余白だけが残らないよう、セクションの下の間隔もこのウィジェットが持つ。

**配置**: `client/lib/ui/component/app_drawer.dart`

ヘッダーの称号の下に「イベント開催中」の印を添える。

いずれも取得に失敗した場合は表示しない。案内が出ないだけで、業績画面やドロワーの他の内容には影響しない。

### 12. デバッグ機能

**配置**: `client/lib/ui/feature/settings/debug_screen.dart`

`_SimulatePlectrumConcertVol11Tile` に倣い、各期間のバッジ付与を実行するタイルを追加する。相棒バッジは 2 つ目のバッジ付与に連動するため、専用のタイルは設けない。バッジのリセットと VP のリセットは既存のタイルで共用できるため追加しない。

Remote Config のフラグはデバッグ画面の一覧で現在値を確認できる。開発中に期間を再現する場合は、Firebase コンソール側で値を切り替える。

## データモデルへの影響

永続化するデータの構造は変更しない。

- `EarnedBadge` に保存される `badge` の値として 3 つの列挙子が増えるのみ
- `PreferenceKey` の追加はなし
- VP は既存の累計値に加算するのみ

## テスト計画

既存のテストと同じ構成で追加する。

| テスト対象                   | 配置                                                        | 観点                                                                                                                             |
| ---------------------------- | ----------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| `currentYearEndEventPhase`   | `test/ui/feature/home/year_end_event_presenter_test.dart`    | 両方 false なら null / 年の瀬のみ true / 年明けのみ true / 両方 true なら年明け                                                  |
| `YearEndEventPresenter`      | 同上                                                         | 期間外は付与しない / 各期間の初回は付与する / 2 回目は付与しない / 片方のみでは相棒バッジが付かない / 2 つ目の獲得で相棒バッジも付与される / 相棒バッジは重複付与されない / VP が正しく加算される / デバッグ用の付与は期間外でも動く |
| `obtainableYearEndEventBadges` | 同上                                                       | 期間外は空 / 獲得済みは返さない / 相棒バッジはもう一方の期間を獲得済みのときだけ返す / すべて獲得済みなら空                       |
| `yearEndEventGuideBadges`    | 同上                                                         | 案内の公開が無効なら開催中でも空 / 公開が有効でも開催していなければ空 / 両方満たせば返す                                         |
| `YearEndEventBadgeQueue`     | 同上                                                         | 先頭から 1 件ずつ取り除ける / 空でも例外にならない                                                                                |
| `dailyLoginBonusVP`          | `test/ui/feature/home/home_presenter_test.dart` (既存に追加) | 期間中は 2VP / 期間外は 1VP                                                                                                       |
| `AwardDailyLoginBonus`       | 同上                                                         | 期間中は 2VP と年越しボーナスの通知 / 期間外は 1VP と通常の通知                                                                   |
| `AppBadgeExtension`          | `test/ui/component/app_badge_extension_test.dart`            | すべてのバッジが表示名と説明文を持つ / 表示名が重複しない / 追加したバッジの文言が仕様どおり                                      |

このうち、**両方のフラグが `false` のときに何も起こらないことを検証するケースは、イベントの受入テストではなく一般ユーザーへの無影響を保証する回帰テストとして扱う**。「トランクベース開発での安全性」の節を参照。

既存の `test/ui/feature/code_scanner/code_scanner_presenter_test.dart` が Remote Config 参照プロバイダーを上書きしているため、同じ方法で上書きする。

メッセージ送信の経路が Remote Config を参照するようになるため、既存の
`Home Presenter - Chat Messages` のテストにも同じ上書きを追加する。

## 運用上の注意

### 配信前に文言のレビューを行う

要件定義書の「配慮方針」に反する語 (「夜勤」「皆勤」「お休み中」など) が混入していないことを、以下の 2 箇所について配信前に確認する。

1. アプリに固定で持つ文言 (バッジの表示名・説明文、通知の見出し) — コードレビューで確認する
2. Remote Config に設定するサジェストの文言 — Firebase コンソールへ反映する前に確認する

とくに 2 はアプリの更新を経ずに本番へ反映されるため、レビューを通さずに設定しない。

### フラグの反映はアプリの再起動時

[root_app.dart](/client/lib/ui/root_app.dart) のコメントにあるとおり、Remote Config の更新は次回起動時に有効化される方式を採っている。そのため、期間の開始当日の 0 時ちょうどにフラグを切り替えても、すでにアプリを起動しているユーザーにはその場で反映されない。

**年の瀬の開始は前日までにフラグを `true` にし、終了も翌日以降に `false` にする**運用を前提とする。要件上も「年の瀬」「年明け」の範囲であればよく、分単位の厳密さは求められない。早めに有効化されて年の瀬のバッジが 1 日早く獲得できても、ユーザーが損をすることはない。

ただし、**年明けへの切り替えだけは前日に行ってはならない**。理由は次節に記す。

### 期間の切り替え手順

年の瀬の期間から年明けの期間へ移る際は、**年の瀬のフラグを `false` にし、年明けのフラグを `true` にする**。両方が `true` の状態になっても年明けが優先されるため、切り替えの順序による事故は起きないが、デバッグ画面での確認を容易にするため、不要なフラグは落としておく。

**切り替えは 1/1 以降に行う。前日 (12/31) に年明けのフラグを立ててはならない。** 年明けが優先される仕様のため、12/31 に値を取得して再起動したユーザーは期間が年明けと判定され、告知で「12/31 まで」としている年の瀬のバッジを獲得できなくなる。

「前日までにフラグを立てる」という原則をここだけ適用しないのは、二つの運用上の要請が衝突するためである。前倒しは反映漏れを防ぐための措置だが、期間の切り替えにおいては、前倒しがそのまま年の瀬の期間を削ることになる。すでにアプリを起動しているユーザーに年明けの開始が届くのが再起動後になる不便より、年の瀬のバッジを取り逃すことのほうが損失が大きいと判断した。

| 操作 | 実施日 | 理由 |
| --- | --- | --- |
| 年の瀬を `true` | 開始の前日まで | 早く有効化されてもユーザーは損をしない |
| 案内を `true` | 年の瀬の開始の前日まで | 開催と同時に案内が出る状態にする。文言を確かめてから公開したい場合は後ろ倒しにしてよい |
| 年の瀬を `false` / 年明けを `true` | **1/1 以降** | 前日に行うと年の瀬のバッジを獲得できなくなる |
| 年明けを `false` / 案内を `false` | 終了の翌日以降 | 早く無効化すると獲得できる期間が削られる |

案内のフラグは開催のフラグと独立しているため、案内だけを先に止める、開催だけを先に始める、といった運用もできる。

### 年の瀬の期間を開催できなかった場合

配信が間に合わず年の瀬の期間を開催しなかった場合、「年の瀬の寄り道」バッジは誰も獲得できず、その結果「ゆく年くる年の相棒」も成立しない。未獲得のバッジは業績画面に表示されない仕様のため、ユーザーが取り逃しに気づくことはない。この場合は、年明けの期間のみのイベントとして告知する。

### 終了後にバッジを獲得できないことの扱い

フラグを `false` に戻すと、以後は会話してもバッジを獲得できない。獲得済みのバッジは業績画面に残り続ける。二次元コードのように「もう獲得できない」ことを伝えるダイアログ (`BadgeUnavailableDialog`) に相当する導線は本イベントには設けない。会話自体は期間外でも通常どおり成立するため、ユーザーの操作が失敗する場面が存在しないためである。

これは配慮方針とも整合する。期間を逃したユーザーに「取れなかったもの」を突きつけない。

## 将来の拡張 (本イベントの対象外)

### 年末年始限定の肖像画

`SupporterTitleExtension.imagePath` が返す肖像画を期間中だけ差し替える案。画像アセットの用意が前提となるため、本イベントには含めない。

なお、「期間中に N 日ログインする」形の追加バッジは、技術的には既存のログイン日の記録から新しい永続化なしに実現できるが、配慮方針により今後も採用しない。

## セルフレビュー

既存の仕組みとの整合性、および配慮方針との整合性を確認した結果を記載する。

### 整合していることを確認した点

- **バッジの付与経路**: 「獲得済みか確認 → `EarnedBadge` を作成 → リポジトリに追加 → VP を加算」という順序を `CodeScannerPresenter` および `AwardFirstLaunchBadge` と揃えた
- **`await` をまたぐ `ref` の扱い**: `CodeScannerPresenter` と同じく、`await` より前に `Future` と `notifier` を取得し、以降は `ref` に触れない方針とした
- **Remote Config の例外処理**: 既存のフラグと同じく、取得に失敗した場合は「機能を有効にしない」側にフォールバックする
- **ドメインモデルの配置**: `YearEndEventPhase` は UI に依存しない純粋な列挙型のため `data/model/` に置き、表示に関わる属性は UI 層の extension が持つという既存の分離に従う
- **デバッグ機能**: 既存のバッジと同様に、付与をシミュレートするタイルを用意する
- **新しい永続化を追加しない**: `PreferenceKey` を増やさずに実現でき、保存データの移行も不要
- **AI の生成文に依存しない**: カヴィヴァラさんのプロンプトを変更しないため、配慮方針の検証対象が固定文言に限定される
- **トランクベース開発との整合**: すべての変更がフラグ `false` で無影響になることを経路ごとに確認し、段階的なマージ順序と回帰テストを定めた

### 検出した懸念と対応

#### 1. 年末年始に働いている人を疎外・揶揄する設計になっていないか

当初案では、イベントのテイストを「カヴィヴァラさんのシフトにユーザーが付き合う」としながら、報酬の名前を「仕事納めの夜勤」「仕事始めの挨拶回り」「年またぎ皆勤手当」としていた。これは**ユーザー自身を夜勤・出勤・皆勤の側に置く構図**であり、実際に年末年始働いている人にとっては、自分の現実が報酬の名前として消費されることになる。とくに「皆勤」は、休まないことを称える語であり、休めない職場文化を肯定する言葉である。

**対応**: 構図を組み直した。働いているのはカヴィヴァラさんだけであり、ユーザーは「顔を出した人」「そばにいた人」として描く。報酬名はユーザーの勤勉さではなくカヴィヴァラさんと過ごした時間を指すものに変更し、労働を指す語と皆勤を称える語を要件定義書で明文的に禁止した。あわせて、連続ログインを獲得条件にしないこと、獲得期間を 6〜7 日と広く取ること、未獲得バッジを表示しないことを、配慮を担保する設計上の性質として明記した。

カヴィヴァラさんの「ブラック企業仕込みの愛社精神」という既存の人物設定は変更していない。キャラクターがそうであることと、ユーザーの勤勉さを報酬として称えることは別である、という線引きを設計方針とした。

#### 2. VP の意味が「応援 (課金) の累計」から乖離する

`SupporterTitle` は「ヴィヴァサポーター」という名前が示すとおり、本来は応援課金に対する称号である。一方、無償で VP を得る経路はすでに存在する (初回メッセージ 10VP、ログイン 1VP/日、公演来場 30VP)。本イベントも無償の経路を増やすため、課金していないユーザーが `beginner` (10VP) や `intermediate` (30VP) に到達しやすくなる。

**対応**: 期間ごとのバッジを 3VP、相棒バッジを 9VP とし、報酬の重心は「両方の期間に顔を出した」相棒バッジに置いたまま、全体を抑えた。想定日程の全日参加で最大 41VP、通常のログイン分を除いた上乗せは 28VP となり、単発で現地参加が必要な「公演来場 30VP」を超えない。

バッジ 3 つ分の 15VP は 2 回の会話で到達でき、残りの上乗せはログインボーナスの増量分である。毎日開けない人でも報酬の主要部分は取り切れるため、配慮方針とも整合する。

なお上乗せのうちログインボーナス分 (13VP) は期間の長さに比例する。期間を短くすればその分だけ下がり、さらに抑えたい場合は増量そのものを取りやめる選択肢もある。ただし増量時の「年越しボーナス」の通知は、アプリ内でイベントに気づく接点の 1 つでもある。

#### 3. 2 つのバッジを同時に獲得するとダイアログが重なる

年明けの期間に、年をまたいで初めて会話したユーザーは「年明けの一声」と「ゆく年くる年の相棒」を同時に獲得する。単純に実装すると、ダイアログが 2 枚同時に積まれて 1 枚目が見えなくなる。

**対応**: プレゼンターの状態を単一の `EarnedBadge?` ではなく `List<EarnedBadge>` とし、会話画面が獲得順に 1 枚ずつ表示する設計にした。これは「バッジダイアログ → ログインボーナス通知」の順序を制御している既存実装と同じ考え方である。

#### 4. 両方のフラグが同時に `true` になりうる

Remote Config のフラグは独立しているため、運用ミスで両方が `true` になる可能性がある。

**対応**: `currentYearEndEventPhase` で年明けを優先する、と明示的に定義した。年をまたいだ後に年の瀬のバッジを配ってしまう事態を避けるためである。この優先順位はテストで固定する。

#### 5. バッジ列挙子の削除がデータ破壊につながる

`EarnedBadge` は `AppBadge` を列挙子の名前で JSON に永続化している。期間限定バッジだからといって将来列挙子を削除すると、そのバッジを獲得済みのユーザーで `EarnedBadgesRepository.build()` の `fromJson` が例外を投げ、獲得済みバッジの一覧全体が読めなくなる。

**対応**: 本設計書に「列挙子は削除しない」ことを明記した。なお、新しいバージョンでバッジを獲得した後に古いバージョンへダウングレードした場合も同じ問題が起きるが、これは本イベント固有ではなく既存の仕組みが元々抱えるものであり、ストア経由では通常発生しないため、本イベントでは対応しない。

#### 6. 「バッジ」と「称号」の用語が混在している

アプリ内では `AppBadge` を「バッジ」と呼ぶ箇所 (業績画面「獲得済みバッジ」、`BadgeAcquiredDialog`「バッジを獲得しました」) と、「称号」と呼ぶ箇所 ([badge_unavailable_dialog.dart](/client/lib/ui/feature/code_scanner/badge_unavailable_dialog.dart)「この称号は現在入手できません」) がある。`SupporterTitle` も「称号」である。

**対応**: 本イベントの文言は、多数派かつ `AppBadge` 本来の呼称である「バッジ」に統一する。既存の `BadgeUnavailableDialog` の文言は本イベントの変更範囲外とし、別課題として扱う。

#### 7. ダイアログの表示タイミングが会話を遮る可能性

メッセージ送信の直後にダイアログを出すと、カヴィヴァラさんの返答が読めない。

**対応**: 付与処理の呼び出しを、AI の応答ストリームを受け切った後 (`hasError` が `false` の分岐) に配置した。なお、ログインボーナス通知は起動直後、バッジのダイアログは会話後であり時間差があるため、両者が重なる場面への追加の制御は設けない。

#### 8. 開催時刻を分単位で制御できない

「フラグが true の期間をイベント期間とする」方針と、Remote Config が次回起動時に反映される実装の組み合わせにより、0 時ちょうどの切り替えはできない。年をまたぐタイミングをまたいだ切り替えが必要なため、単一期間のイベントよりも運用の手数が増える。

**対応**: 各期間の前日までにフラグを立てる運用を前提とし、「期間の切り替え手順」として明記した。厳密な時刻制御が必要であれば端末時刻による日付判定を併用することになるが、時刻改変による不正獲得を許す代償が大きいため採らない。

#### 9. 付与とダイアログの状態を 1 つのプロバイダーに持たせると祝福が消える

当初の設計では、付与を行うプレゼンターが祝福待ちのバッジ一覧を状態として保持する想定だった。しかしこのプレゼンターは、付与の途中でリポジトリが破棄されないよう `earnedBadgesRepository` を監視する必要がある。監視すると、バッジを追加した瞬間に自身が再構築され、**状態が初期値に戻って祝福が表示されない**。実装中に判明した。

**対応**: 祝福の待ち行列を `YearEndEventBadgeQueue` として分離し、リポジトリを監視しない独立したプロバイダーにした。表示前に破棄されて祝福が失われないよう、既存の `CurrentAiAnswerCaution` と同じく `keepAlive` とした。

#### 10. 機能が未完成のまま `main` に入った状態でリリースされうる

トランクベース開発であるため、分割したプルリクエストの途中でリリースが行われる可能性がある。3 (付与ロジック) までがマージされ 4 (ダイアログ表示) が未マージの状態でフラグを `true` にすると、バッジは付与されるが祝福が表示されない、という中途半端な体験になる。

**対応**: 変更箇所ごとのフラグ OFF 時の挙動を一覧で定め、Remote Config に値を作成していない状態でも `getBool` が `false` を返すことに依拠して無影響を担保した。さらに、フラグ判定を `currentYearEndEventPhase` の 1 箇所に集約し、OFF 時に何も起こらないことを回帰テストで固定する。フラグを `true` にしてよいのは全プルリクエストのマージと実機確認の後である、と運用条件を明記した。

#### 11. 付与してしまった VP は回収できない

VP とバッジは端末内に保存されるため、付与量を誤ったまま公開すると、フラグを戻しても既に付与された分は取り消せない。

**対応**: ロールバックの節に明記し、VP の定数をフラグ有効化前の確認事項に含めた。計測ができないこと (懸念は告知設計書に記載) と同じく、ローカル保存という既存の構成に由来する制約であり、本イベントでは受け入れる。

### レビューで判断を仰ぎたい点

1. **文言が配慮方針を満たしているか**。「年の瀬の寄り道」「年明けの一声」「ゆく年くる年の相棒」、説明文、通知の「年越しボーナス」、サジェストの例文について、年末年始に働いている人が読んで不快にならないかを確認してほしい
2. **報酬の VP 量** (期間バッジ 3VP ×2、相棒バッジ 9VP、ログインボーナス 2VP/日) が妥当か。上乗せは最大 28VP で「公演来場 30VP」の範囲に収めている
3. **イベント期間**。想定の 12/26〜12/31 / 1/1〜1/7 でよいか。本日時点で年の瀬の期間まで日が浅いため、年明けの期間のみでの開催も選択肢になる
4. **実装範囲**。3 つのバッジすべてを今回含めるか、相棒バッジを次回以降に見送るか

## 関連ドキュメント

- [年末年始イベント 要件定義書](/doc/requirement/year-end-and-new-year-event.md)
- [年末年始イベント 告知設計書](/doc/promotion/year-end-and-new-year-event.md)
- [カヴィヴァラ応援課金機能 技術設計書](/doc/design/support-cavivara-donation.md)
