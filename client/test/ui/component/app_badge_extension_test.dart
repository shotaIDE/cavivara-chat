import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/ui/component/app_badge_extension.dart';

void main() {
  group('AppBadgeExtension', () {
    test('すべてのバッジが表示名と説明文を持つこと', () {
      for (final badge in AppBadge.values) {
        expect(badge.displayName, isNotEmpty, reason: badge.name);
        expect(badge.description, isNotEmpty, reason: badge.name);
      }
    });

    test('表示名がバッジ間で重複しないこと', () {
      final displayNames = AppBadge.values
          .map((badge) => badge.displayName)
          .toSet();

      expect(displayNames.length, AppBadge.values.length);
    });

    test('すべてのバッジがグラデーションの色を3色持つこと', () {
      for (final badge in AppBadge.values) {
        expect(badge.gradientColors.length, 3, reason: badge.name);
      }
    });

    test('年末年始イベントのバッジの表示名と説明文が仕様どおりであること', () {
      expect(AppBadge.yearEnd2026.displayName, '年の瀬の寄り道');
      expect(
        AppBadge.yearEnd2026.description,
        '年の瀬に、留守番中のカヴィヴァラさんに顔を出しました。',
      );

      expect(AppBadge.newYear2027.displayName, '年明けの一声');
      expect(
        AppBadge.newYear2027.description,
        '年が明けて、カヴィヴァラさんに最初の一声をかけました。',
      );

      expect(AppBadge.yearCrossing2026To2027.displayName, 'ゆく年くる年の相棒');
      expect(
        AppBadge.yearCrossing2026To2027.description,
        '年をまたいで、カヴィヴァラさんのそばにいました。',
      );
    });

    test('年末年始イベントのバッジは画像ではなくアイコンで表現すること', () {
      expect(AppBadge.yearEnd2026.imagePath, isNull);
      expect(AppBadge.newYear2027.imagePath, isNull);
      expect(AppBadge.yearCrossing2026To2027.imagePath, isNull);
    });
  });
}
