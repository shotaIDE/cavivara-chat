import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/ui/feature/auth/account_link_screen.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('AccountLinkScreen', () {
    Widget createApp() {
      return const ProviderScope(
        child: MaterialApp(home: AccountLinkScreen()),
      );
    }

    testWidgets('提供元ごとの引き継ぎボタンが表示されること', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      expect(find.text('Googleアカウントで引き継ぐ'), findsOneWidget);
      expect(find.text('Appleアカウントで引き継ぐ'), findsOneWidget);
    });

    testWidgets('引き継げる範囲の注記が表示されること', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      // VPや称号まで引き継がれると受け取られないよう、範囲を明示している。
      expect(
        find.textContaining('別の端末には引き継がれません'),
        findsOneWidget,
      );
    });

    testWidgets('結びつけを始めていなければ閉じられること', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      // ルートが挿入する `PopScope` と取り違えないよう、この画面の中から探す。
      final popScope = tester.widget<PopScope<Object?>>(
        find.descendant(
          of: find.byType(AccountLinkScreen),
          matching: find.byType(PopScope<Object?>),
        ),
      );

      expect(popScope.canPop, isTrue);
    });

    testWidgets('最初の表示でボタンが押せる状態であること', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      final googleButton = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.text('Googleアカウントで引き継ぐ'),
          matching: find.byType(ElevatedButton),
        ),
      );

      expect(googleButton.onPressed, isNotNull);
    });
  });
}
