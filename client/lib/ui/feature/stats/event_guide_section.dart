import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/year_end_event_guide.dart';
import 'package:house_worker/ui/component/app_badge_extension.dart';
import 'package:house_worker/ui/component/app_badge_icon.dart';
import 'package:house_worker/ui/component/haptic_feedback_helper.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:material_ui/material_ui.dart';

/// 年末年始イベントの案内を表示するセクション。
///
/// X での告知を見ていないユーザーにも、アプリを普通に使っているだけでイベントに
/// 気づけるようにするための導線である。開催前は予告を、開催中はこれから獲得できる
/// バッジの案内を表示する。
///
/// 予告・案内のいずれも公開が有効化されていない場合は何も表示しない。開催中の案内は
/// 獲得できるバッジが残っていない場合にも表示せず、期間が終われば消えるため、
/// 取り逃したユーザーに獲得できなかったバッジを見せ続けることはない。
class EventGuideSection extends ConsumerStatefulWidget {
  const EventGuideSection({required this.onTalk, super.key});

  /// カヴィヴァラさんと話す導線が選ばれたときの処理
  final VoidCallback onTalk;

  @override
  ConsumerState<EventGuideSection> createState() => _EventGuideSectionState();
}

class _EventGuideSectionState extends ConsumerState<EventGuideSection> {
  /// 見たものとして記録済みの案内
  ///
  /// 同じ案内を描画のたびに記録しないために持つ。段階が切り替わって案内の内容が
  /// 変わった場合は、改めて記録する。
  YearEndEventGuide? _markedGuide;

  @override
  Widget build(BuildContext context) {
    // 取得に失敗した場合は案内を出さない。業績画面の他の内容まで巻き添えで
    // 表示できなくなることを避ける。
    final guide = ref.watch(yearEndEventGuideProvider).value;
    if (guide == null) {
      return const SizedBox.shrink();
    }

    _markAsSeen(guide);

    final theme = Theme.of(context);

    final (String sectionTitleText, Widget card) = switch (guide) {
      YearEndEventGuideUpcoming() => (
        '開催予定のイベント',
        const _UpcomingEventCard(),
      ),
      YearEndEventGuideOngoing(:final obtainableBadges) => (
        '開催中のイベント',
        _OngoingEventCard(
          obtainableBadges: obtainableBadges,
          onTalk: widget.onTalk,
        ),
      ),
    };

    final sectionTitle = Text(
      sectionTitleText,
      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        sectionTitle,
        const SizedBox(height: 16),
        card,
        // 非表示のときに余白だけが残らないよう、間隔はこのセクションに持たせる
        const SizedBox(height: 48),
      ],
    );
  }

  /// 案内を表示したことを記録し、メニューの印を消す。
  ///
  /// 描画中にプロバイダーを更新できないため、フレームの描画後に記録する。実際に
  /// この画面に案内を描いてから記録するため、印だけが消えて案内を読めていない、
  /// ということは起きない。
  void _markAsSeen(YearEndEventGuide guide) {
    if (_markedGuide == guide) {
      return;
    }
    _markedGuide = guide;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }

      // 記録の失敗はプレゼンター側で握りつぶすため、ここでは待ち受けない。
      unawaited(
        ref
            .read(yearEndEventGuideSeenMarkerProvider.notifier)
            .markCurrentStageAsSeen(),
      );
    });
  }
}

/// 案内に表示するイベントの名前
///
/// 告知と同じ呼び方にし、X で見た人がアプリ内で同じものだと分かるようにする。
const yearEndEventDisplayName = '年越しの留守番';

/// 開催中の案内に表示するイベントの説明
///
/// 期間中に何をすれば獲得できるかだけを伝える。過ごし方を前提にした表現や、
/// 毎日通うことを促す表現は用いない。
const ongoingEventDescription =
    'カヴィヴァラさんに一言かけると、'
    'いまの期間だけのバッジを獲得できます。';

/// 予告に表示するイベントの説明
///
/// 開催中の説明と同じく、カヴィヴァラさんが留守番をしているという事実だけを置く。
/// 読む人がその時期をどう過ごすかには触れない。
const upcomingEventDescription =
    '年の瀬と年明けに、結社の事務所で留守番をしているカヴィヴァラさんへ'
    '一言かけると、その期間だけのバッジを獲得できます。';

/// 予告に表示する期間 1 件の日程
typedef YearEndEventSchedule = ({String phaseName, String period});

/// 予告に表示する各期間の日程
///
/// 日付は表示のためだけに持つ。開催しているか否かの判定には一切使わず、Remote
/// Config の段階で決める。端末の時刻を変えても獲得できる期間は変わらない。
const List<YearEndEventSchedule> yearEndEventSchedules = [
  (phaseName: '年の瀬', period: '12/26 〜 12/31'),
  (phaseName: '年明け', period: '1/1 〜 1/7'),
];

/// 予告に表示する日程の但し書き
///
/// 実際の開催と終了は運営側の切り替えで決まるため、表示している日程とずれること
/// がある。あらかじめ前後しうると伝えておき、ずれた場合に「予告と違う」と
/// 受け取られないようにする。
///
/// 日程が動くこと自体をカヴィヴァラさんの留守番の都合として置き、ユーザーの
/// 予定や過ごし方には触れない。
const upcomingEventScheduleNote = '留守番の日程は、前後することがあります。';

/// 開催前の予告のカード
///
/// まだ獲得できるものがないため、バッジの一覧と会話画面への導線は置かない。
/// 開催前に獲得対象を並べると、期間を逃したときに「取れなかったもの」の一覧に
/// なってしまう。
class _UpcomingEventCard extends StatelessWidget {
  const _UpcomingEventCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final eventName = Text(
      yearEndEventDisplayName,
      style: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.bold,
      ),
    );

    final eventDescription = Text(
      upcomingEventDescription,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );

    final scheduleNote = Text(
      upcomingEventScheduleNote,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            eventName,
            const SizedBox(height: 8),
            eventDescription,
            const SizedBox(height: 20),
            for (final schedule in yearEndEventSchedules) ...[
              _ScheduleRow(
                phaseName: schedule.phaseName,
                period: schedule.period,
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 4),
            scheduleNote,
          ],
        ),
      ),
    );
  }
}

/// 予告に表示する期間 1 件の行
class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({required this.phaseName, required this.period});

  final String phaseName;
  final String period;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Icon(
          Icons.event,
          size: 20,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 12),
        Text(
          phaseName,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            period,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// 開催中の案内のカード
class _OngoingEventCard extends StatelessWidget {
  const _OngoingEventCard({
    required this.obtainableBadges,
    required this.onTalk,
  });

  /// いまの期間にこれから獲得できるバッジ
  final List<AppBadge> obtainableBadges;

  /// カヴィヴァラさんと話す導線が選ばれたときの処理
  final VoidCallback onTalk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final eventName = Text(
      yearEndEventDisplayName,
      style: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.bold,
      ),
    );

    final eventDescription = Text(
      ongoingEventDescription,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );

    final talkButton = SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () {
          HapticFeedbackHelper.lightImpact();
          onTalk();
        },
        icon: const Icon(Icons.chat),
        label: const Text('カヴィヴァラさんと話す'),
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            eventName,
            const SizedBox(height: 8),
            eventDescription,
            const SizedBox(height: 20),
            for (final badge in obtainableBadges) ...[
              _ObtainableBadgeTile(badge: badge),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 4),
            talkButton,
          ],
        ),
      ),
    );
  }
}

/// これから獲得できるバッジ 1 件の行
class _ObtainableBadgeTile extends StatelessWidget {
  const _ObtainableBadgeTile({required this.badge});

  final AppBadge badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        AppBadgeIcon(badge: badge, size: 48),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                badge.displayName,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                badge.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
