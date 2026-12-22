import 'package:house_worker/data/model/app_badge.dart';
import 'package:material_ui/material_ui.dart';

extension AppBadgeExtension on AppBadge {
  String get displayName => switch (this) {
    AppBadge.firstLaunch => 'カヴィヴァラの世界に足を踏み入れる',
    AppBadge.plectrumConcertVol11 => '結社公演Vol.11の出席者',
    AppBadge.yearEnd2026 => '年の瀬の寄り道',
    AppBadge.newYear2027 => '年明けの一声',
    AppBadge.yearCrossing2026To2027 => 'ゆく年くる年の相棒',
  };

  IconData get icon => switch (this) {
    // 「足を踏み入れる」をモチーフにした歩くアイコン
    AppBadge.firstLaunch => Icons.directions_walk,
    // 来場をモチーフにしたお祝いアイコン（画像が無い場合のフォールバック）
    AppBadge.plectrumConcertVol11 => Icons.celebration,
    // 留守番に付き合って一服する様子をモチーフにしたアイコン
    AppBadge.yearEnd2026 => Icons.local_cafe,
    // 年明けに声をかける様子をモチーフにしたアイコン
    AppBadge.newYear2027 => Icons.waving_hand,
    // 年をまたいで付き合った間柄をモチーフにしたアイコン
    AppBadge.yearCrossing2026To2027 => Icons.handshake,
  };

  /// バッジの背景に使うグラデーション色（左上→右下）
  List<Color> get gradientColors => switch (this) {
    AppBadge.firstLaunch => const [
      Color(0xFFFFE082),
      Color(0xFFFFB300),
      Color(0xFFEF6C00),
    ],
    AppBadge.plectrumConcertVol11 => const [
      Color(0xFF424242),
      Color(0xFF212121),
      Color(0xFF000000),
    ],
    // 年の瀬の静けさを表す藍から紺
    AppBadge.yearEnd2026 => const [
      Color(0xFF5C6BC0),
      Color(0xFF303F9F),
      Color(0xFF1A237E),
    ],
    // 年明けの空を表す金から朱
    AppBadge.newYear2027 => const [
      Color(0xFFFFE082),
      Color(0xFFFFA726),
      Color(0xFFE64A19),
    ],
    // 両方の期間に参加した証を表す金
    AppBadge.yearCrossing2026To2027 => const [
      Color(0xFFFFF59D),
      Color(0xFFE6B422),
      Color(0xFFB8860B),
    ],
  };

  /// バッジに使う画像のアセットパス。
  ///
  /// 画像を持つバッジの場合のみパスを返し、アイコンで表現するバッジでは null を返す。
  String? get imagePath => switch (this) {
    AppBadge.firstLaunch => null,
    AppBadge.plectrumConcertVol11 =>
      'assets/image/plectrum-rc-eye-catch_11.png',
    AppBadge.yearEnd2026 => null,
    AppBadge.newYear2027 => null,
    AppBadge.yearCrossing2026To2027 => null,
  };

  String get description => switch (this) {
    AppBadge.firstLaunch => 'アプリを初めて起動しました。',
    AppBadge.plectrumConcertVol11 => 'プレクトラム結社公演Vol.11に来場しました。',
    AppBadge.yearEnd2026 => '年の瀬に、留守番中のカヴィヴァラさんに顔を出しました。',
    AppBadge.newYear2027 => '年が明けて、カヴィヴァラさんに最初の一声をかけました。',
    AppBadge.yearCrossing2026To2027 => '年をまたいで、カヴィヴァラさんのそばにいました。',
  };
}
