# アカウントの引き継ぎ

## 概要

ゲストユーザー (Firebase Authentication の匿名アカウント) に、Google / Apple のアカウントを結びつける。結びつけたアカウントでは、アプリを入れ直した後も同じユーザーIDで入り直せる。

要件は [アカウントの引き継ぎの要件定義書](/doc/requirement/account-link.md) を参照。

## 要件

- 既定では一般のユーザーに一切影響しないこと
- 機能本体と案内を別々に公開できること
- 引き継げない人 (すでにアカウントで利用中) には導線を出さないこと
- 案内の印は、一度見たら消えること

## アーキテクチャ

### レイヤー構成

| レイヤー | 対象 | 役割 |
| --- | --- | --- |
| Service | `AuthService` | 外部アカウントの結びつけとサインイン (既存・変更なし) |
| Service | `RemoteConfigService` | 2 つのフィーチャートグルの取得 |
| Repository | `SeenAccountLinkGuideRepository` | 案内を見たか否かの永続化 |
| Presenter | `account_link_presenter.dart` | 公開可否・案内の表示可否・引き継ぎの実行 |
| UI | `AccountLinkScreen` / `LoginScreen` / `SettingsScreen` / `AppDrawer` | 導線と文言 |

`AuthService` の `linkWithGoogle` / `linkWithApple` / `signInWithGoogle` / `signInWithApple` は実装済みのものをそのまま使う。本件での変更はない。

### フィーチャートグル

`RemoteConfigParameterKey` に 2 つのキーを追加し、それぞれにアクセサーを設ける。

| プロバイダー | パラメーター | 既定値 |
| --- | --- | --- |
| `enableAccountLinkProvider` | `enableAccountLink` | false |
| `enableAccountLinkGuideProvider` | `enableAccountLinkGuide` | false |

いずれも `FirebaseRemoteConfig.instance` の例外を捕捉し、無効側へフォールバックする。Firebase の初期化に失敗してもアプリを続行する既存方針に合わせたものであり、設定画面やログイン画面が巻き添えで開けなくなることを防ぐ。

#### 起動時に取得するようにした理由

これまで起動時には `activate()` のみを行い、値の取得はリアルタイム更新に任せて次回起動で反映していた (Firebase のドキュメントの Strategy 3)。この方式では、アプリを入れ直した直後の初回セッションにフェッチ済みの値が 1 つも存在せず、公開済みの設定が一切効かない。

入り直しの導線は、まさにその初回セッションで出す必要がある。そのため `ensureActivateFetchedRemoteConfigs` で、まず `fetch()` を 3 秒で打ち切りつつ試み、その成否によらず `activate()` を一度だけ行うようにした。

取得と有効化を分けているのは、`timeout` が元の処理を取り消さないためである。`fetchAndActivate()` を打ち切ると、起動を続けた後に取得が完了して値が有効化されうる。設定のプロバイダーは有効化を監視していないため、起動時に読んだ設定は古い値のまま、後から読む設定だけが新しい値になり、1 つのセッションの中で食い違う。`fetch()` は値を有効化しないため、打ち切った後に完了しても、その値が効くのは次回の起動からである。

この変更は起動経路に入るため、他の Remote Config の設定にも影響する。いずれも初回セッションから効くようになる方向の変更である。

### 公開可否の集約

Remote Config の値を各画面から直接読まない。「機能を有効にするまで一般ユーザーに影響しない」ことを確認すべき箇所を 1 か所に集めるため、次のプロバイダーを経由する。

| プロバイダー | 真になる条件 |
| --- | --- |
| `canLinkAccount` | `enableAccountLink` かつ ゲストユーザー |
| `canSignInWithAccount` | `enableAccountLink` |
| `isAccountLinkGuideVisible` | `enableAccountLinkGuide` かつ `canLinkAccount` |
| `hasUnreadAccountLinkGuide` | `isAccountLinkGuideVisible` かつ 未読 |

`canSignInWithAccount` だけアカウント種別で絞らないのは、ログイン画面がサインイン前に開かれるためである。

`isAccountLinkGuideVisible` が `canLinkAccount` を内包するため、案内のパラメーターだけを true にしても案内は出ない。案内から辿り着く先が閉じている状態を作れないようにしている。

### 案内の既読管理

`SeenAccountLinkGuideRepository` が `PreferenceKey.seenAccountLinkGuide` に真偽値 1 つを保存する。年末年始イベントの案内と違い、案内の内容が段階によって入れ替わることはないため、段階の集合ではなく真偽値で足りる。

引き継ぎ済みか否かはこの記録では判断しない。アカウント種別 (`UserProfileAnonymous` か否か) で判断するため、別の端末で引き継いだ場合にも案内は出ない。

## 実装詳細

### 結びつけに link を使う理由

`signInWithCredential` で新しくサインインすると、別のユーザーIDになり、それまでの匿名アカウントに戻れなくなる。`linkWithCredential` / `linkWithProvider` はユーザーIDを保ったまま資格情報を追加するため、引き継ぎにはこちらを使う。

### ref の寿命

`AccountLinkGuideSeenMarker` と `AccountLinkPresenter`、および `StartResult` は、呼び出し元が `read` するだけで監視しない。提供元のサインイン画面を開いている間は特に長く、await をまたぐ間に破棄されうるため、次の 2 点を守る。

- `ref` への参照は最初の await より前にすべて同期的に済ませ、以降は取得済みの Future / notifier だけを使う
- 保持しているリポジトリが巻き添えで破棄されないよう、処理の間だけ `ref.keepAlive()` で保持する

`build` でリポジトリを `watch` ではなく `listen` するのも同じ理由による。`watch` では記録した瞬間に自身が再構築され、`keepAlive` が解けてしまう。

### 案内を見た記録のタイミング

設定画面の `initState` で記録する。ユーザー情報はこの画面の先頭に表示されるため、画面を開いた時点で読まれたものとして扱ってよい。

記録に失敗しても握りつぶす。メニューに印が残るだけで案内は読めており、次に開いたときに改めて記録を試みる。

### 利用の開始を 1 つの状態で止める

ログイン画面には「はじめる」(匿名) と、引き継いだアカウントでの入り直しの 2 つの開始操作がある。実行中の状態は画面が 1 つだけ持ち、両方を同時に止める。

区画ごとに状態を持つと、提供元の画面から戻った後の通信待ちの間に匿名サインインが並行して走りうる。後から完了したほうが Firebase のユーザーを上書きするため、引き継いだアカウントではなくゲストとしてホームへ進んでしまう。

### 入り直しで新しいユーザーが作られた場合

`signInWithGoogle` / `signInWithApple` は、引き継ぎに使われていないアカウントが選ばれると新しいユーザーを作って成功を返す。入り直しの導線ではこれを失敗として扱い、`SignInResult.isNewUser` を見て `AccountNotLinkedException` を投げる。

作られたユーザーは `AuthService.deleteCurrentUser` で削除する。作成直後であるため再認証は不要である。一時的な失敗で空のユーザーが残らないよう、削除は一度だけ再試行する。

それでも削除できなかった場合は、サインアウトのみ行い、そのユーザーID を `NotLinkedUserIdsRepository` に記録する。残った空のユーザーで再び入り直そうとすると `isNewUser` は false になるため、新規か否かだけでは判別できないからである。記録と突き合わせて、引き継がれていないアカウントとして改めて拒む。

記録を読めなかった場合は、空として扱い新規か否かだけで判断する。記録を読めないことを理由に、入り直せるはずの人を拒むことは避ける。

**残る限界**: この記録は端末内にあるため、アプリを入れ直すと失われる。削除に失敗した状態でさらに入れ直し、同じアカウントで試した場合は、引き継げたものとして扱われる。これを完全に塞ぐには、引き継ぎが完了したことをサーバー側に記録する必要がある。VPや称号のサーバー側への保存と同じ土台であり、本件の対象外とした。

### 起動をまたぐ検証

認証に成功した時点で、Firebase は認証状態を端末に書き込む。そこから後始末を終えるまでの間にアプリが終了すると、検証できていない認証状態だけが残る。起動時の判定 (`appInitialRoute`) はユーザーの存在しか見ないため、そのままでは引き継いでいないアカウントでホーム画面へ進んでしまう。入れ直さなくても判定を迂回できる経路である。

次の 2 つで塞ぐ。

1. 認証を始める前に `AccountRestoreInProgressRepository` へ記録し、後始末まで終えたら消す
2. 起動時に、ゲストユーザーでないアカウントについて、引き継ぎに使われていないと分かっているか、前回の手続きが完了していない場合はサインアウトする

ユーザーID の記録は削除より先に行う。削除の途中で終了されても、次に同じアカウントで試されたときに拒めるようにするためである。削除できた場合はそのIDが再び現れないため、記録が残っていても害はない。

前回の手続きが完了していない場合は、結果が分からないため安全側に倒してサインアウトする。正しく引き継げていたアカウントであれば、もう一度入り直せば通る。

記録の消去は、**認証状態が確定したことを確かめられた場合に限る**。

| 経路 | 記録を消すか |
| --- | --- |
| 引き継ぎ済みと確かめられた | 消す |
| 認証自体が失敗した | 認証状態が残っていなければ消す |
| 引き継がれていないと判明し、後始末できた | 消す |
| 後始末できなかった | 消さない (起動時の確認に委ねる) |

ユーザーID の記録に失敗しても、後始末は必ず行う。記録できないことを理由に、検証できていない認証状態を残したまま終えてはならない。

起動時には、認証状態が残っていない場合にも記録を消す。残したままにすると、その後に正しく結びつけたアカウントまで、次回起動で未検証として扱ってしまう。

確認に使う 2 つのリポジトリは自動破棄の対象であり、`read` で取得した Future は猶予を超えると完了前に破棄される。確認とその後の消去を終えるまで `listen` で保持する。

### iOS の URL スキーム

Google のサインインは、認証後にアプリへ戻るためのコールバック用 URL スキームを必要とする。`Info.plist` の `CFBundleURLTypes` に、Flavor ごとの `*.xcconfig` が定義済みの `GOOGLE_SERVICE_REVERSED_CLIENT_ID` を参照して登録する。

**未確認の前提**: 各 Flavor の `GoogleService-Info.plist` には `CLIENT_ID` と `REVERSED_CLIENT_ID` が含まれていない。iOS の Google サインイン SDK はクライアント ID をこのファイルから読むため、実機での確認時にこの点も併せて確かめる必要がある。

### 手続き中の再入場を防ぐ

実行中か否かは引き継ぎ画面の状態として持つため、画面を閉じると失われる。手続き中に設定画面へ戻って開き直すと、最初の処理が続いている間に二度目を始められてしまう。

`PopScope` の `canPop` を実行中は false にし、閉じる操作自体を止める。これにより、再入場による二重実行と、閉じている間に終わって知らせが出せない状態の両方を防ぐ。

ログイン画面は最初のルートであり閉じられないため、同じ対処は不要である。

### 失敗時の文言

`AuthService` が投げる例外型をそのまま画面まで伝播させ、画面側で `switch` して文言を組み立てる。事象ごとに異なる文言を出すため、どの事象であったかを画面が判別できるようにしている。

中断 (`cancelled`) はユーザー自身が取りやめた操作であるため、何も表示しない。文言を組み立てる関数は、この場合に `null` を返す。

## 対象ファイル

### 追加

- `client/lib/data/repository/account_restore_in_progress_repository.dart`
- `client/lib/data/repository/not_linked_user_ids_repository.dart`
- `client/lib/data/repository/seen_account_link_guide_repository.dart`
- `client/lib/ui/feature/auth/account_link_presenter.dart`
- `client/lib/ui/feature/auth/account_link_screen.dart`

### 変更

- `client/ios/Runner/Info.plist`: Google のサインインのコールバック用 URL スキーム
- `client/lib/data/model/sign_in_result.dart`: `AccountNotLinkedException` の追加
- `client/lib/data/service/auth_service.dart`: `deleteCurrentUser` の追加
- `client/lib/data/model/remote_config_snapshot.dart`: パラメーターキーの追加
- `client/lib/data/model/preference_key.dart`: 既読キーの追加
- `client/lib/data/service/remote_config_service.dart`: アクセサーの追加と、起動時に取得するよう変更
- `client/lib/ui/feature/auth/login_screen.dart`: 入り直しの導線と、開始操作の共通の実行中状態
- `client/lib/ui/feature/auth/login_presenter.dart`: await をまたぐ `ref` の参照を解消
- `client/lib/ui/root_presenter.dart`: 起動時に検証できていない認証状態をサインアウト
- `client/lib/ui/feature/settings/settings_screen.dart`: 引き継ぎへの導線と NEW の印
- `client/lib/ui/component/app_drawer.dart`: 「設定」への印
- `client/lib/ui/component/app_drawer_menu_button.dart`: 未読判定に案内を合流
- `client/lib/ui/feature/settings/debug_screen.dart`: 既読のリセット

## 関連ドキュメント

- [アカウントの引き継ぎの要件定義書](/doc/requirement/account-link.md)
- [SharedPreferences を使うときの設計](/doc/how-to-design-when-using-shared-preferences.md)
