import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/ui/component/app_drawer_menu_button.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('AppDrawerMenuButton', () {
    Widget createApp({
      bool hasUnreadYearEndEventGuide = false,
      bool hasUnreadAccountLinkGuide = false,
    }) {
      return ProviderScope(
        overrides: [
          hasUnreadYearEndEventGuideProvider.overrideWith(
            (_) => hasUnreadYearEndEventGuide,
          ),
          hasUnreadAccountLinkGuideProvider.overrideWith(
            (_) => hasUnreadAccountLinkGuide,
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(leading: const AppDrawerMenuButton()),
            drawer: const Drawer(child: Text('メニューの中身')),
          ),
        ),
      );
    }

    testWidgets('見ていないイベントの案内があるときは印が表示されること', (tester) async {
      await tester.pumpWidget(createApp(hasUnreadYearEndEventGuide: true));
      await tester.pump();

      expect(find.byType(Badge), findsOneWidget);
    });

    testWidgets('見ていないアカウント引き継ぎの案内があるときは印が表示されること', (tester) async {
      await tester.pumpWidget(createApp(hasUnreadAccountLinkGuide: true));
      await tester.pump();

      expect(find.byType(Badge), findsOneWidget);
    });

    testWidgets('複数の案内が未読でも印は1つだけ表示されること', (tester) async {
      await tester.pumpWidget(
        createApp(
          hasUnreadYearEndEventGuide: true,
          hasUnreadAccountLinkGuide: true,
        ),
      );
      await tester.pump();

      expect(find.byType(Badge), findsOneWidget);
    });

    testWidgets('見ていない案内がないときは印が表示されないこと', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      expect(find.byType(Badge), findsNothing);
    });

    testWidgets('タップするとドロワーが開くこと', (tester) async {
      await tester.pumpWidget(createApp(hasUnreadYearEndEventGuide: true));
      await tester.pump();

      await tester.tap(find.byType(AppDrawerMenuButton));
      await tester.pumpAndSettle();

      expect(find.text('メニューの中身'), findsOneWidget);
    });
  });
}
