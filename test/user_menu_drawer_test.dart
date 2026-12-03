import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/screens/profile_screen.dart';
import 'package:enclavd/screens/settings_screen.dart';
import 'package:enclavd/services/sound_service.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/user_menu_drawer.dart';

void main() {
  setUp(() => SoundService.muted = true);
  tearDown(() => SoundService.muted = false);

  group('formatPrestige (site number_format dot separators)', () {
    test('thousands use dots, not commas', () {
      expect(formatPrestige(0), '0');
      expect(formatPrestige(999), '999');
      expect(formatPrestige(1000), '1.000');
      expect(formatPrestige(1234567), '1.234.567');
      expect(formatPrestige(1000000), '1.000.000');
    });
  });

  group('UserMenuDrawer', () {
    Future<void> pumpDrawer(WidgetTester tester,
        {VoidCallback? onSignOut}) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(
          drawer: UserMenuDrawer(onSignOut: onSignOut ?? () {}),
        ),
      ));
      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // slide in
    }

    // The grouped layout is taller than the 600px viewport; scroll the drawer's list.
    Future<void> scrollDrawerToBottom(WidgetTester tester) async {
      await tester.drag(find.byType(ListView), const Offset(0, -250));
      await tester.pump();
    }

    testWidgets('shows the menu without a profile entry', (tester) async {
      await pumpDrawer(tester);

      // Profile is reachable from the main navigation, so the drawer no
      // longer duplicates it.
      expect(find.text('Profile'), findsNothing);
      expect(find.text('Control Panel'), findsNothing,
          reason: 'admin-only item removed at the user request');
      expect(find.text('Account settings'), findsOneWidget);
      expect(find.text('App settings'), findsOneWidget);
      expect(find.text('Quote of the day'), findsOneWidget,
          reason: 'the feature has its own menu entry, not buried in settings');
      expect(find.text('Your Journal'), findsOneWidget,
          reason: 'the journal has its own menu entry next to the quote');
      await scrollDrawerToBottom(tester);
      expect(find.text('Test Results'), findsNothing,
          reason: 'Test Results entry removed at the user request');
      expect(find.text('Rank'), findsOneWidget,
          reason: 'the ranks page is reachable from the community menu');
      expect(find.text('Invitations'), findsOneWidget);
      expect(find.text('Legal'), findsOneWidget);
      expect(find.text('Report an issue'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      // The about card sits after the menu items; drag a little more.
      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pump();
      expect(find.text('ABOUT'), findsOneWidget,
          reason: 'section labels render uppercase');
      expect(find.text('iOS/Android native app'), findsOneWidget);
      expect(find.text('Community Powered'), findsOneWidget);
      expect(find.text('What\'s new'), findsOneWidget);
    });

    testWidgets('Sign out fires the callback', (tester) async {
      var signedOut = false;
      await pumpDrawer(tester, onSignOut: () => signedOut = true);

      await scrollDrawerToBottom(tester);
      await tester.tap(find.text('Sign out'));
      await tester.pump();
      expect(signedOut, isTrue);
    });

    testWidgets('App settings opens the settings screen', (tester) async {
      await pumpDrawer(tester);

      await tester.tap(find.text('App settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // route push
      await tester.pump();
      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  });
}
