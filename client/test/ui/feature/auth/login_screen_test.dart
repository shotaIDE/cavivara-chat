import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:house_worker/ui/feature/auth/login_screen.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('LoginScreen', () {
    Widget createApp({required bool canSignInWithAccount}) {
      return ProviderScope(
        overrides: [
          canSignInWithAccountProvider.overrideWith(
            (_) => canSignInWithAccount,
          ),
        ],
        child: const MaterialApp(home: LoginScreen()),
      );
    }

    testWidgets('機能が有効化されていない場合は入り直しの導線を出さないこと', (tester) async {
      await tester.pumpWidget(createApp(canSignInWithAccount: false));
      await tester.pump();

      expect(find.text('はじめる'), findsOneWidget);
      expect(find.text('Googleアカウントで入る'), findsNothing);
      expect(find.text('Appleアカウントで入る'), findsNothing);
    });

    testWidgets('機能が有効な場合は入り直しの導線を出すこと', (tester) async {
      await tester.pumpWidget(createApp(canSignInWithAccount: true));
      await tester.pump();

      expect(find.text('アカウントを引き継いでいる場合'), findsOneWidget);
      expect(find.text('Googleアカウントで入る'), findsOneWidget);
      expect(find.text('Appleアカウントで入る'), findsOneWidget);
    });

    testWidgets('最初の表示ではすべての開始ボタンが押せること', (tester) async {
      await tester.pumpWidget(createApp(canSignInWithAccount: true));
      await tester.pump();

      final startButton = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.text('はじめる'),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(startButton.onPressed, isNotNull);

      for (final label in ['Googleアカウントで入る', 'Appleアカウントで入る']) {
        final button = tester.widget<OutlinedButton>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(OutlinedButton),
          ),
        );
        expect(button.onPressed, isNotNull, reason: label);
      }
    });
  });
}
