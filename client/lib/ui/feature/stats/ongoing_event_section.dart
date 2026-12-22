import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/ui/component/app_badge_extension.dart';
import 'package:house_worker/ui/component/app_badge_icon.dart';
import 'package:house_worker/ui/component/haptic_feedback_helper.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:material_ui/material_ui.dart';

/// 開催中の年末年始イベントの案内を表示するセクション。
///
/// X での告知を見ていないユーザーにも、アプリを普通に使っているだけで開催に
/// 気づけるようにするための導線である。
///
/// 案内の公開が有効化されていない場合、開催していない場合、これから獲得できる
/// バッジが残っていない場合は、いずれも何も表示しない。期間が終われば消えるため、
/// 取り逃したユーザーに獲得できなかったバッジを見せ続けることはない。
class OngoingEventSection extends ConsumerWidget {
  const OngoingEventSection({required this.onTalk, super.key});

  /// カヴィヴァラさんと話す導線が選ばれたときの処理
  final VoidCallback onTalk;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 取得に失敗した場合は案内を出さない。業績画面の他の内容まで巻き添えで
    // 表示できなくなることを避ける。
    final obtainableBadges =
        ref.watch(yearEndEventGuideBadgesProvider).value ?? const <AppBadge>[];
    if (obtainableBadges.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);

    final sectionTitle = Text(
      '開催中のイベント',
      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
    );

    final eventName = Text(
      ongoingEventDisplayName,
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        sectionTitle,
        const SizedBox(height: 16),
        Card(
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
        ),
        // 非表示のときに余白だけが残らないよう、間隔はこのセクションに持たせる
        const SizedBox(height: 48),
      ],
    );
  }
}

/// 案内に表示するイベントの名前
///
/// 告知と同じ呼び方にし、X で見た人がアプリ内で同じものだと分かるようにする。
const ongoingEventDisplayName = '年越しの留守番';

/// 案内に表示するイベントの説明
///
/// 期間中に何をすれば獲得できるかだけを伝える。過ごし方を前提にした表現や、
/// 毎日通うことを促す表現は用いない。
const ongoingEventDescription =
    'カヴィヴァラさんに一言かけると、'
    'いまの期間だけのバッジを獲得できます。';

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
