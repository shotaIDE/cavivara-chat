import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:material_ui/material_ui.dart';

/// ドロワーを開くメニューボタン。
///
/// まだ見ていない案内があるときは、小さな丸い印を添える。ドロワーの印は
/// メニューを開かなければ目に入らないため、閉じた状態のメニューにも「何かある」と
/// 分かる合図を出し、案内まで辿り着いてもらいやすくする。
///
/// 印を添える以外は、[Scaffold] が既定で表示するメニューボタンと同じに保つ。
class AppDrawerMenuButton extends ConsumerWidget {
  const AppDrawerMenuButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 取得に失敗した場合や公開が有効化されていない場合は false となり、印を出さない。
    //
    // 案内は複数の種類がありうるため、いずれか 1 つでも未読であれば印を出す。
    // 印は「ドロワーの中に新しいものがある」という合図であり、種類ごとに印を
    // 分けても、閉じた状態のメニューでは見分けようがないためである。
    final hasUnreadYearEndEventGuide =
        ref.watch(hasUnreadYearEndEventGuideProvider).value ?? false;
    final hasUnreadAccountLinkGuide =
        ref.watch(hasUnreadAccountLinkGuideProvider).value ?? false;
    final hasUnreadGuide =
        hasUnreadYearEndEventGuide || hasUnreadAccountLinkGuide;

    // 印の色は、ドロワーの中のイベントの印と同じ系統の色に合わせる。既定の
    // エラー色のままだと、不具合や警告を知らせているように見えてしまう。
    final menuIcon = hasUnreadGuide
        ? Badge(
            backgroundColor: Theme.of(context).colorScheme.tertiary,
            child: const Icon(Icons.menu),
          )
        : const Icon(Icons.menu);

    // 丸い印は見た目でしか伝わらないため、読み上げにも分かるよう説明を添える。
    // 開く操作の説明自体は、端末の言語設定に合わせた既定の文言をそのまま使う。
    final openDrawerTooltip = MaterialLocalizations.of(
      context,
    ).openAppDrawerTooltip;
    final tooltip = hasUnreadGuide
        ? '$openDrawerTooltip（お知らせがあります）'
        : openDrawerTooltip;

    return IconButton(
      icon: menuIcon,
      tooltip: tooltip,
      onPressed: () => Scaffold.of(context).openDrawer(),
    );
  }
}
