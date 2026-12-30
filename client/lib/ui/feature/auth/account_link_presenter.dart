import 'dart:async';

import 'package:house_worker/data/model/user_profile.dart';
import 'package:house_worker/data/repository/seen_account_link_guide_repository.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/data/service/error_report_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'account_link_presenter.g.dart';

final _logger = Logger('AccountLinkPresenter');

/// いまアカウントを引き継げるか否か。
///
/// 引き継げるのは、機能が有効化されていて、かつゲストユーザーの場合に限る。
/// すでにアカウントで利用しているユーザーには引き継ぐものがないため、導線ごと
/// 出さない。
///
/// 機能の提供可否に関わる経路はすべてこのプロバイダーを通し、Remote Config の値を
/// 個々の画面から直接読まない。「機能を有効にするまで一般ユーザーに影響しない」
/// ことを確認すべき箇所を 1 箇所に集約するためである。
@riverpod
Future<bool> canLinkAccount(Ref ref) async {
  if (!ref.watch(enableAccountLinkProvider)) {
    return false;
  }

  final userProfile = await ref.watch(currentUserProfileProvider.future);

  return userProfile is UserProfileAnonymous;
}

/// ログイン画面に、引き継いだアカウントで入る導線を出すか否か。
///
/// ログイン画面はまだサインインしていない状態で開かれるため、[canLinkAccount] の
/// ようにアカウント種別で絞ることはできない。機能の有効化だけで判断する。
///
/// 結びつけたアカウントで入り直せなければ、引き継いでおく意味がない。そのため
/// 引き継ぎ画面と同じパラメーターで制御し、片方だけが提供される状態にしない。
@riverpod
bool canSignInWithAccount(Ref ref) {
  return ref.watch(enableAccountLinkProvider);
}

/// アカウント引き継ぎの案内を表示するか否か。
///
/// 案内の公開が有効化されていて、かついまその人が実際に引き継げる場合にのみ
/// 表示する。引き継げない人に案内を出すと、開いても何もできない導線になる。
@riverpod
Future<bool> isAccountLinkGuideVisible(Ref ref) async {
  if (!ref.watch(enableAccountLinkGuideProvider)) {
    return false;
  }

  return ref.watch(canLinkAccountProvider.future);
}

/// ホーム画面のメニューに、まだ見ていない案内がある印を出すか否か。
///
/// 出すのは、案内が表示される状態であり、かつ設定画面で案内をまだ見ていない場合に
/// 限る。何を見せてよいかの判断は [isAccountLinkGuideVisible] に委ね、ここでは
/// 「見たか否か」だけを上乗せする。印だけが出て開いても何もない、という食い違いを
/// 避けるためである。
///
/// 見た後も印が残り続けると、印が「新しいものがある」という意味を失うため、
/// 一度見た後は出さない。
@riverpod
Future<bool> hasUnreadAccountLinkGuide(Ref ref) async {
  final isVisibleFuture = ref.watch(isAccountLinkGuideVisibleProvider.future);
  final hasSeenFuture = ref.watch(
    seenAccountLinkGuideRepositoryProvider.future,
  );

  final isVisible = await isVisibleFuture;
  if (!isVisible) {
    return false;
  }

  final hasSeen = await hasSeenFuture;

  return !hasSeen;
}

/// 設定画面で案内を見たことを記録するプレゼンター。
///
/// 記録した後の印は、以降 [hasUnreadAccountLinkGuide] が出さなくなる。
@riverpod
class AccountLinkGuideSeenMarker extends _$AccountLinkGuideSeenMarker {
  @override
  void build() {
    // 記録の途中 (await 後) に、参照先が破棄されないよう購読してこのプロバイダーの
    // 生存期間中は保持する。`watch` では記録した瞬間に自身が再構築され、保持が
    // 解けてしまう。
    //
    // 表示可否も保持する。await 中に破棄されると、取得済みの Future が
    // `Exception` ではない形で失敗し、下の捕捉をすり抜ける。
    ref
      ..listen(seenAccountLinkGuideRepositoryProvider, (_, _) {})
      ..listen(isAccountLinkGuideVisibleProvider, (_, _) {});
  }

  /// 案内を見たものとして記録する。
  ///
  /// 案内が表示されない状態では何もしない。
  Future<void> markAsSeen() async {
    // await をまたいで ref を使うと、その間にこのプロバイダーが破棄されて ref が
    // 無効化される場合がある。そのため、ref への参照は await より前にすべて同期的に
    // 済ませ、以降は取得済みの Future / notifier だけを使う。
    final isVisibleFuture = ref.read(isAccountLinkGuideVisibleProvider.future);
    final repository = ref.read(
      seenAccountLinkGuideRepositoryProvider.notifier,
    );
    final errorReportService = ref.read(errorReportServiceProvider);

    // 呼び出し元はこのプロバイダーを監視しないため、記録の途中で破棄されうる。
    // 破棄されると保持しているリポジトリも併せて破棄されるため、記録が終わるまで
    // 明示的に保持する。
    final keepAliveLink = ref.keepAlive();

    try {
      // 案内が表示されない状態で記録すると、後から案内を公開したときに既読として
      // 扱われ、印が出ないまま終わってしまう。
      final isVisible = await isVisibleFuture;
      if (!isVisible) {
        return;
      }

      await repository.markAsSeen();
    } on Exception catch (e, stack) {
      // 呼び出し元は結果を待ち受けないため、例外を伝播させると未処理例外になる。
      // 記録できなくてもメニューに印が残るだけで案内は読めるため、記録だけ行って
      // 握りつぶす。次に設定画面を開いたときに改めて記録を試みる。
      _logger.warning('アカウント引き継ぎの案内を見たことを記録できませんでした', e);

      unawaited(errorReportService.recordError(e, stack));
    } finally {
      keepAliveLink.close();
    }
  }
}

/// アカウントの引き継ぎを実行するプレゼンター。
///
/// 引き継ぎは、いま使っているアカウントを保ったまま、Firebase Authentication の
/// 匿名アカウントに外部アカウントを結びつける (link) ことで行う。新しく
/// サインインし直すと別のアカウントになり、それまでのアカウントに戻れない。
///
/// 失敗した場合は [AuthService] が投げる例外をそのまま伝播させる。事象ごとに
/// 異なる文言を出すため、どの事象であったかを画面側で判別できるようにしている。
///
/// 実行中か否かは状態として持たない。このプロバイダーを監視すると、構築直後の
/// 1 フレームだけ実行中として扱われ、ボタンが押せない状態から始まってしまう。
/// 実行中の制御は、呼び出し元の画面が自身の状態として持つ。
@riverpod
class AccountLinkPresenter extends _$AccountLinkPresenter {
  @override
  void build() {}

  /// Google アカウントと結びつける。
  Future<void> linkWithGoogle() async {
    await _link((authService) => authService.linkWithGoogle());
  }

  /// Apple アカウントと結びつける。
  Future<void> linkWithApple() async {
    await _link((authService) => authService.linkWithApple());
  }

  Future<void> _link(Future<void> Function(AuthService) link) async {
    // 結びつけの完了を待つ間にこのプロバイダーが破棄されうるため、ref への参照は
    // await より前に済ませる。
    final authService = ref.read(authServiceProvider);

    await link(authService);

    _logger.info('Linked the anonymous account with a third-party account.');
  }
}
