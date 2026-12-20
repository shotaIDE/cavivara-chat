import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/year_end_event_phase.dart';
import 'package:house_worker/data/repository/earned_badges_repository.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'year_end_event_presenter.g.dart';

/// 各期間のバッジ獲得時に付与するVP
const yearEndEventPhaseBadgeVP = 5;

/// 年をまたいで両方の期間に参加した場合に付与するVP
const yearCrossingBadgeVP = 15;

/// 年をまたいで両方の期間に参加した場合に獲得できるバッジ
const AppBadge yearCrossingBadge = AppBadge.yearCrossing2026To2027;

/// 現在開催中の年末年始イベントの期間を返すプロバイダー。
///
/// どちらの期間も開催していない場合は null を返す。
///
/// イベント機能の経路はすべてこのプロバイダーを通し、Remote Config のフラグを
/// 個々の画面やプレゼンターから直接読まない。「機能を有効にするまで一般ユーザーに
/// 影響しない」ことを確認すべき箇所を 1 箇所に集約するためである。
///
/// 運用ミスで両方のフラグが true になった場合は、より後の期間である年明けを
/// 優先する。年をまたいだ後に年の瀬のバッジを配ることになる事態を避けるため。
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

/// 獲得した年末年始イベントのバッジのうち、まだ祝福を表示していないもの。
///
/// 1 回の会話で 2 つのバッジを獲得することがあるため、獲得順の待ち行列として保持し、
/// 画面側が 1 件ずつ取り出して表示する。
///
/// 表示前にプロバイダーが破棄されると祝福が失われるため、自動破棄しない。
@Riverpod(keepAlive: true)
class YearEndEventBadgeQueue extends _$YearEndEventBadgeQueue {
  @override
  List<EarnedBadge> build() => const [];

  /// 獲得したバッジを獲得順に追加する。
  void addAll(List<EarnedBadge> badges) {
    if (badges.isEmpty) {
      return;
    }

    state = [...state, ...badges];
  }

  /// 表示を終えた先頭の 1 件を取り除く。
  void consumeFirst() {
    final current = state;
    if (current.isEmpty) {
      return;
    }

    state = current.sublist(1);
  }
}

/// 年末年始イベントのバッジ付与を担うプレゼンター。
///
/// メッセージ送信を契機に呼び出され、獲得条件を満たしたバッジとVPを付与する。
/// 付与したバッジは [YearEndEventBadgeQueue] に積み、画面側が祝福を表示する。
@riverpod
class YearEndEventPresenter extends _$YearEndEventPresenter {
  /// 付与処理の実行中か否か。
  ///
  /// 付与の途中で再度呼び出されると、獲得済みの判定が走る前に二重付与されうるため、
  /// 実行中は後続の呼び出しを無視する。
  bool _isAwarding = false;

  @override
  void build() {
    // 付与処理の途中（await後）にリポジトリが破棄されないよう、依存関係として
    // 監視し、このプロバイダーの生存期間中はリポジトリを保持する。
    ref
      ..watch(earnedBadgesRepositoryProvider)
      ..watch(vivaPointRepositoryProvider);
  }

  /// メッセージ送信を契機にバッジの獲得条件を判定し、満たしていれば付与する。
  ///
  /// 開催期間外は何も行わない。付与したバッジは祝福の待ち行列に積む。
  Future<void> tryAwardOnMessageSent() async {
    final phase = ref.read(currentYearEndEventPhaseProvider);
    if (phase == null) {
      return;
    }

    // 付与の完了後はこのプロバイダーが破棄されうるため、await より前に取得する。
    // 待ち行列は自動破棄しないため、以降も notifier を使い続けられる。
    final badgeQueue = ref.read(yearEndEventBadgeQueueProvider.notifier);

    final awardedBadges = await _award(phase);

    badgeQueue.addAll(awardedBadges);
  }

  /// 開催状況によらず、指定した期間のバッジ付与を実行し、付与したバッジを返す
  /// (デバッグ用)。
  ///
  /// デバッグ画面から各期間の獲得を再現するために使う。祝福の待ち行列には積まない。
  /// デバッグ画面は会話画面とは別の経路で祝福を表示するため、両者が同じ待ち行列を
  /// 取り合わないようにしている。
  Future<List<EarnedBadge>> awardForDebug(YearEndEventPhase phase) =>
      _award(phase);

  Future<List<EarnedBadge>> _award(YearEndEventPhase phase) async {
    if (_isAwarding) {
      return const [];
    }
    _isAwarding = true;

    // このプロバイダーは呼び出し元で read されるだけで監視されないため、付与の
    // 途中で自動破棄されうる。破棄されると、監視している各リポジトリも併せて
    // 破棄され、取得済みの notifier への書き込みが失敗する。付与が終わるまで
    // 明示的に保持する。
    final keepAliveLink = ref.keepAlive();

    try {
      return await _awardWithoutGuard(phase);
    } finally {
      keepAliveLink.close();
      _isAwarding = false;
    }
  }

  Future<List<EarnedBadge>> _awardWithoutGuard(YearEndEventPhase phase) async {
    // await をまたいで ref を使うと、その間にこのプロバイダーが破棄されて ref が
    // 無効化される場合がある。そのため、ref への参照は await より前にすべて同期的に
    // 済ませ、以降は取得済みの Future / notifier だけを使う。
    final earnedBadgesFuture = ref.read(earnedBadgesRepositoryProvider.future);
    final earnedBadgesRepository = ref.read(
      earnedBadgesRepositoryProvider.notifier,
    );
    final vivaPointRepository = ref.read(vivaPointRepositoryProvider.notifier);

    final earnedBadges = await earnedBadgesFuture;

    // すでにその期間のバッジを獲得済みの場合は、二重付与しない
    final phaseBadge = _badgeOf(phase);
    final alreadyEarned = earnedBadges.any(
      (badge) => badge.badge == phaseBadge,
    );
    if (alreadyEarned) {
      return const [];
    }

    final awardedAt = DateTime.now();
    final awardedBadges = <EarnedBadge>[];

    final earnedPhaseBadge = EarnedBadge(
      badge: phaseBadge,
      earnedAt: awardedAt,
    );
    await earnedBadgesRepository.add(earnedPhaseBadge);
    await vivaPointRepository.addPoint(yearEndEventPhaseBadgeVP);
    awardedBadges.add(earnedPhaseBadge);

    // 今回の付与で両期間のバッジが揃った場合は、年をまたいで付き合った証も
    // 併せて付与する。`earnedBadges` は今回の付与より前の状態であるため、
    // 今回付与した期間を除いた残りの期間が揃っているかを確認する。
    final hasEveryPhaseBadge = YearEndEventPhase.values.every(
      (other) =>
          other == phase ||
          earnedBadges.any((badge) => badge.badge == _badgeOf(other)),
    );
    final hasCrossingBadge = earnedBadges.any(
      (badge) => badge.badge == yearCrossingBadge,
    );
    if (hasEveryPhaseBadge && !hasCrossingBadge) {
      final earnedCrossingBadge = EarnedBadge(
        badge: yearCrossingBadge,
        earnedAt: awardedAt,
      );
      await earnedBadgesRepository.add(earnedCrossingBadge);
      await vivaPointRepository.addPoint(yearCrossingBadgeVP);
      awardedBadges.add(earnedCrossingBadge);
    }

    return awardedBadges;
  }

  /// 期間に対応するバッジを返す。
  ///
  /// 対応はUI層の表示属性ではなく付与ロジックの関心事のため、ここで解決する。
  AppBadge _badgeOf(YearEndEventPhase phase) => switch (phase) {
    YearEndEventPhase.yearEnd => AppBadge.yearEnd2026,
    YearEndEventPhase.newYear => AppBadge.newYear2027,
  };
}
