import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:house_worker/data/model/supporter_title.dart';
import 'package:house_worker/data/model/year_end_event_guide.dart';
import 'package:house_worker/ui/component/cavivara_portrait.dart';
import 'package:house_worker/ui/component/haptic_feedback_helper.dart';
import 'package:house_worker/ui/component/supporter_title_caption.dart';
import 'package:house_worker/ui/component/supporter_title_extension.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:house_worker/ui/feature/settings/support_cavivara_presenter.dart';
import 'package:material_ui/material_ui.dart';

class AppDrawer extends ConsumerWidget {
  const AppDrawer({
    super.key,
    required this.isTalkSelected,
    required this.isAchievementSelected,
    required this.onSelectTalk,
    required this.onSelectAchievement,
    required this.onSelectCamera,
    required this.onSelectSettings,
  });

  final bool isTalkSelected;
  final bool isAchievementSelected;
  final VoidCallback onSelectTalk;
  final VoidCallback onSelectAchievement;
  final VoidCallback onSelectCamera;
  final VoidCallback onSelectSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 称号は取得できなくてもメニューは表示するため、値のみ取り出す
    final currentTitle = ref
        .watch(supportCavivaraPresenterProvider)
        .value
        ?.currentTitle;

    // 予告・案内のどちらを出すかの判断はプロバイダーに集約されている。取得に
    // 失敗した場合や公開が有効化されていない場合は null となり、印を出さない
    final eventGuide = ref.watch(yearEndEventGuideProvider).value;

    // 設定画面にまだ見ていない案内があるか。取得に失敗した場合や公開が有効化されて
    // いない場合は false となり、印を出さない
    final hasUnreadAccountLinkGuide =
        ref.watch(hasUnreadAccountLinkGuideProvider).value ?? false;

    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            _buildHeader(context, currentTitle, eventGuide: eventGuide),
            const Divider(),
            _buildTalkTile(context),
            _buildCameraTile(context),
            _buildSettingsTile(
              context,
              hasUnreadGuide: hasUnreadAccountLinkGuide,
            ),
          ],
        ),
      ),
    );
  }

  /// 額縁付きの肖像画と称号を表示し、タップで業績画面へ遷移するヘッダー。
  ///
  /// イベントの開催前と開催中は印を添える。X での告知を見ていないユーザーにも、
  /// アプリを普通に使っているだけでイベントに気づき、業績画面の予告・案内まで
  /// たどり着けるようにするためである。
  Widget _buildHeader(
    BuildContext context,
    SupporterTitle? currentTitle, {
    required YearEndEventGuide? eventGuide,
  }) {
    final header = Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      child: Column(
        children: [
          CavivaraPortrait(
            frameColor: currentTitle?.color,
            imagePath: currentTitle?.imagePath,
            maxWidth: 120,
            simplified: true,
          ),
          if (currentTitle != null) ...[
            const SizedBox(height: 16),
            SupporterTitleCaption(title: currentTitle),
          ],
          if (eventGuide != null) ...[
            const SizedBox(height: 12),
            _EventChip(guide: eventGuide),
          ],
        ],
      ),
    );

    return Semantics(
      button: true,
      onTapHint: '業績画面を開く',
      child: InkWell(
        onTap: () {
          HapticFeedbackHelper.onNavigationTap();
          Navigator.of(context).pop();
          if (!isAchievementSelected) {
            onSelectAchievement();
          }
        },
        child: header,
      ),
    );
  }

  Widget _buildTalkTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.chat),
      title: const Text('トーク'),
      selected: isTalkSelected,
      onTap: () {
        HapticFeedbackHelper.onNavigationTap();
        Navigator.of(context).pop();
        if (!isTalkSelected) {
          onSelectTalk();
        }
      },
    );
  }

  Widget _buildCameraTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.camera_alt),
      title: const Text('カメラ'),
      onTap: () {
        HapticFeedbackHelper.onNavigationTap();
        Navigator.of(context).pop();
        onSelectCamera();
      },
    );
  }

  /// 設定画面へ遷移するタイル。
  ///
  /// 設定画面にまだ見ていない案内があるときは印を添える。メニューボタンの印は
  /// 「ドロワーの中に何かある」ことしか伝えないため、ドロワーを開いた人が
  /// どの項目を見ればよいかを分かるようにする。
  Widget _buildSettingsTile(
    BuildContext context, {
    required bool hasUnreadGuide,
  }) {
    // 印の色は、イベントの印と同じ系統の色に合わせる。既定のエラー色のままだと、
    // 不具合や警告を知らせているように見えてしまう。
    //
    // 丸い印は見た目でしか伝わらないため、読み上げにも分かるよう説明を添える。
    final trailing = hasUnreadGuide
        ? Semantics(
            label: 'お知らせがあります',
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.tertiary,
                shape: BoxShape.circle,
              ),
            ),
          )
        : null;

    return ListTile(
      leading: const Icon(Icons.settings),
      title: const Text('設定'),
      trailing: trailing,
      onTap: () {
        HapticFeedbackHelper.onNavigationTap();
        Navigator.of(context).pop();
        onSelectSettings();
      },
    );
  }
}

/// イベントの開催予定・開催中を示す控えめな印
class _EventChip extends StatelessWidget {
  const _EventChip({required this.guide});

  final YearEndEventGuide guide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final (IconData icon, String label) = switch (guide) {
      YearEndEventGuideUpcoming() => (Icons.event, 'イベント開催予定'),
      YearEndEventGuideOngoing() => (Icons.celebration, 'イベント開催中'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: theme.colorScheme.onTertiaryContainer),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onTertiaryContainer,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
