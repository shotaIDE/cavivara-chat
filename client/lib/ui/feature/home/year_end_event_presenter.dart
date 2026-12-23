import 'dart:async';

import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/year_end_event_guide.dart';
import 'package:house_worker/data/model/year_end_event_phase.dart';
import 'package:house_worker/data/model/year_end_event_stage.dart';
import 'package:house_worker/data/repository/earned_badges_repository.dart';
import 'package:house_worker/data/repository/seen_year_end_event_guide_stages_repository.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/error_report_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'year_end_event_presenter.g.dart';

final _logger = Logger('YearEndEventPresenter');

/// 各期間のバッジ獲得時に付与するVP
const yearEndEventPhaseBadgeVP = 3;

/// 年をまたいで両方の期間に参加した場合に付与するVP
const yearCrossingBadgeVP = 9;

/// 年をまたいで両方の期間に参加した場合に獲得できるバッジ
const AppBadge yearCrossingBadge = AppBadge.yearCrossing2026To2027;

/// 期間に対応するバッジを返す。
///
/// 対応はUI層の表示属性ではなくイベントのロジックの関心事のため、ここで解決する。
AppBadge _badgeOf(YearEndEventPhase phase) => switch (phase) {
  YearEndEventPhase.yearEnd => AppBadge.yearEnd2026,
  YearEndEventPhase.newYear => AppBadge.newYear2027,
};

/// 年末年始イベントで獲得できるバッジ
///
/// 期間を増やしても追従するよう、期間ごとのバッジから導出する。
final Set<AppBadge> _yearEndEventBadges = {
  ...YearEndEventPhase.values.map(_badgeOf),
  yearCrossingBadge,
};

/// 現在開催中の年末年始イベントの期間を返すプロバイダー。
///
/// バッジを獲得できる期間でない場合 (開催前・開催後・未設定) は null を返す。
///
/// バッジとVPの付与に関わる経路はすべてこのプロバイダーを通し、段階を個々の
/// プレゼンターから直接読まない。「機能を有効にするまで一般ユーザーに影響しない」
/// ことを確認すべき箇所を 1 箇所に集約するためである。
///
/// 段階は排他的な 1 つの値として設定されるため、年の瀬と年明けが同時に開催中に
/// なることはない。期間ごとに独立したフラグを持っていたときに必要だった、両方が
/// 有効な場合の優先順位は不要になった。
@riverpod
YearEndEventPhase? currentYearEndEventPhase(Ref ref) {
  final stage = ref.watch(yearEndEventStage2026To2027Provider);

  return switch (stage) {
    YearEndEventStage.yearEnd => YearEndEventPhase.yearEnd,
    YearEndEventStage.newYear => YearEndEventPhase.newYear,
    YearEndEventStage.upcoming || YearEndEventStage.ended || null => null,
  };
}

/// 開催中の期間に、これから獲得できる年末年始イベントのバッジ。
///
/// 開催していない場合と、獲得できるものが残っていない場合は空を返す。開催中の
/// 案内に出すバッジは、このプロバイダーが返したものに限る。
///
/// 相棒のバッジは、もう一方の期間のバッジをすでに獲得している場合にのみ含める。
/// 今の期間では条件を満たしようがないユーザーに「獲得できないもの」を見せると、
/// 取り逃しを突きつけることになるためである。同じ理由で、期間が終われば一覧から
/// 消え、獲得できなかったバッジが残り続けることはない。
@riverpod
Future<List<AppBadge>> obtainableYearEndEventBadges(Ref ref) async {
  final phase = ref.watch(currentYearEndEventPhaseProvider);
  if (phase == null) {
    return const [];
  }

  final earnedBadges = await ref.watch(earnedBadgesRepositoryProvider.future);
  final earnedBadgeTypes = earnedBadges
      .map((earnedBadge) => earnedBadge.badge)
      .toSet();

  final obtainableBadges = <AppBadge>[];

  final phaseBadge = _badgeOf(phase);
  if (!earnedBadgeTypes.contains(phaseBadge)) {
    obtainableBadges.add(phaseBadge);
  }

  final hasEveryOtherPhaseBadge = YearEndEventPhase.values
      .where((other) => other != phase)
      .every((other) => earnedBadgeTypes.contains(_badgeOf(other)));
  if (hasEveryOtherPhaseBadge &&
      !earnedBadgeTypes.contains(yearCrossingBadge)) {
    obtainableBadges.add(yearCrossingBadge);
  }

  return obtainableBadges;
}

/// アプリ内に表示する年末年始イベントの案内。
///
/// 何も表示しない場合は null を返す。開催前は予告を、開催中はこれから獲得できる
/// バッジの案内を返す。段階は排他的であるため、予告と案内が同時に出ることはない。
///
/// 何を出すかは段階だけで決まる。段階の切り替えが、そのまま予告と案内の公開の
/// 切り替えになる。
///
/// ドロワーの印も業績画面のカードも、このプロバイダーの戻り値だけで表示を決める。
/// 表示可否と種別の判断が 1 箇所に集まり、片方だけ出てしまう事態を避けられる。
@riverpod
Future<YearEndEventGuide?> yearEndEventGuide(Ref ref) async {
  final stage = ref.watch(yearEndEventStage2026To2027Provider);

  return switch (stage) {
    YearEndEventStage.upcoming => _upcomingGuide(ref),
    YearEndEventStage.yearEnd ||
    YearEndEventStage.newYear => _ongoingGuide(ref),
    YearEndEventStage.ended || null => null,
  };
}

/// 開催前の予告を返す。出さない場合は null を返す。
Future<YearEndEventGuide?> _upcomingGuide(Ref ref) async {
  final earnedBadges = await ref.watch(earnedBadgesRepositoryProvider.future);

  // すでにこのイベントのバッジを持っている人には予告を出さない。その人にとって
  // イベントはすでに始まっているため、「これから開催」は事実と食い違う。終了時に
  // 段階を開催後へ切り替え忘れた場合に、参加した人へ誤った案内が出ることも防げる。
  final hasAnyEventBadge = earnedBadges.any(
    (earnedBadge) => _yearEndEventBadges.contains(earnedBadge.badge),
  );
  if (hasAnyEventBadge) {
    return null;
  }

  return const YearEndEventGuide.upcoming();
}

/// 開催中の案内を返す。出さない場合は null を返す。
Future<YearEndEventGuide?> _ongoingGuide(Ref ref) async {
  final obtainableBadges = await ref.watch(
    obtainableYearEndEventBadgesProvider.future,
  );
  if (obtainableBadges.isEmpty) {
    return null;
  }

  return YearEndEventGuide.ongoing(obtainableBadges: obtainableBadges);
}

/// ホーム画面のメニューに、まだ見ていない案内がある印を出すか否か。
///
/// 出すのは、案内が表示される状態であり、かついまの段階の案内を業績画面でまだ
/// 見ていない場合に限る。何を見せてよいかの判断は [yearEndEventGuide] に委ね、
/// ここでは「見たか否か」だけを上乗せする。印だけが出て開いても何もない、
/// という食い違いを避けるためである。
///
/// 見た後も印が残り続けると、印が「新しいものがある」という意味を失うため、
/// 一度見た段階では出さない。段階が変われば案内の内容も変わるため、改めて出す。
@riverpod
Future<bool> hasUnreadYearEndEventGuide(Ref ref) async {
  final stage = ref.watch(yearEndEventStage2026To2027Provider);
  if (stage == null) {
    return false;
  }

  final guideFuture = ref.watch(yearEndEventGuideProvider.future);
  final seenStagesFuture = ref.watch(
    seenYearEndEventGuideStagesRepositoryProvider.future,
  );

  final guide = await guideFuture;
  if (guide == null) {
    return false;
  }

  final seenStages = await seenStagesFuture;

  return !seenStages.contains(stage);
}

/// 業績画面で案内を見たことを記録するプレゼンター。
///
/// 記録した段階の印は、以降 [hasUnreadYearEndEventGuide] が出さなくなる。
@riverpod
class YearEndEventGuideSeenMarker extends _$YearEndEventGuideSeenMarker {
  @override
  void build() {
    // 記録の途中 (await 後) にリポジトリが破棄されないよう、購読してこの
    // プロバイダーの生存期間中は保持する。`watch` では記録した瞬間に自身が
    // 再構築され、保持が解けてしまう。
    ref.listen(seenYearEndEventGuideStagesRepositoryProvider, (_, _) {});
  }

  /// いまの段階の案内を見たものとして記録する。
  ///
  /// 案内が表示されない段階では何もしない。
  Future<void> markCurrentStageAsSeen() async {
    final stage = ref.read(yearEndEventStage2026To2027Provider);
    if (stage == null) {
      return;
    }

    final repository = ref.read(
      seenYearEndEventGuideStagesRepositoryProvider.notifier,
    );
    final errorReportService = ref.read(errorReportServiceProvider);

    // 呼び出し元はこのプロバイダーを監視しないため、記録の途中で破棄されうる。
    // 破棄されると保持しているリポジトリも併せて破棄されるため、記録が終わるまで
    // 明示的に保持する。
    final keepAliveLink = ref.keepAlive();

    try {
      await repository.markAsSeen(stage);
    } on Exception catch (e, stack) {
      // 呼び出し元は結果を待ち受けないため、例外を伝播させると未処理例外になる。
      // 記録できなくてもメニューに印が残るだけで案内は読めるため、記録だけ行って
      // 握りつぶす。次に業績画面を開いたときに改めて記録を試みる。
      _logger.warning('年末年始イベントの案内を見たことを記録できませんでした', e);

      unawaited(errorReportService.recordError(e, stack));
    } finally {
      keepAliveLink.close();
    }
  }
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
    // 付与処理の途中（await後）にリポジトリが破棄されないよう、購読して
    // このプロバイダーの生存期間中はリポジトリを保持する。
    //
    // `watch` ではなく `listen` を使う。`watch` だと、バッジやVPを保存した
    // 瞬間にこのプロバイダー自身が再構築され、`_award` で取得した
    // `KeepAliveLink` が解除されて自動破棄が有効に戻ってしまう。呼び出し元は
    // `read` のみで監視していないため、後続の相棒バッジの付与や祝福が失われる。
    // `listen` は再構築を起こさずに相手を保持できる。
    ref
      ..listen(earnedBadgesRepositoryProvider, (_, _) {})
      ..listen(vivaPointRepositoryProvider, (_, _) {});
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
    final errorReportService = ref.read(errorReportServiceProvider);

    final List<EarnedBadge> awardedBadges;
    try {
      awardedBadges = await _award(phase);
    } on Exception catch (e, stack) {
      // 呼び出し元は結果を待ち受けないため、例外を伝播させると未処理例外になる。
      // 付与に失敗しても会話は続けられるべきであり、条件を満たしている限り次回の
      // 送信で改めて付与されるため、記録だけ行って握りつぶす。
      _logger.warning('年末年始イベントのバッジを付与できませんでした', e);

      unawaited(errorReportService.recordError(e, stack));

      return;
    }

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
    final earnedBadgeTypes = earnedBadges
        .map((earnedBadge) => earnedBadge.badge)
        .toSet();

    final awardedAt = DateTime.now();
    final awardedBadges = <EarnedBadge>[];

    // その期間のバッジ。すでに獲得済みの場合は二重付与しない。
    //
    // バッジを保存してからVPを加算する。逆順にすると、途中で中断した場合に次回の
    // 送信でVPが二重に加算される。この順であれば、中断してもVPを取りこぼすだけで
    // 済み、獲得済みのバッジが誤って配り直されることはない。
    final phaseBadge = _badgeOf(phase);
    if (!earnedBadgeTypes.contains(phaseBadge)) {
      final earnedPhaseBadge = EarnedBadge(
        badge: phaseBadge,
        earnedAt: awardedAt,
      );
      await earnedBadgesRepository.add(earnedPhaseBadge);
      await vivaPointRepository.addPoint(yearEndEventPhaseBadgeVP);

      earnedBadgeTypes.add(phaseBadge);
      awardedBadges.add(earnedPhaseBadge);
    }

    // 年をまたいで付き合った証。その期間のバッジを今回付与したかどうかとは独立に
    // 判定する。付与が途中で中断して期間のバッジだけが残った場合でも、次回の送信で
    // 取り戻せるようにするためである。
    final hasEveryPhaseBadge = YearEndEventPhase.values.every(
      (other) => earnedBadgeTypes.contains(_badgeOf(other)),
    );
    if (hasEveryPhaseBadge && !earnedBadgeTypes.contains(yearCrossingBadge)) {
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
}
