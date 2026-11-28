import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/ui/app_nav_bar.dart';

Widget _host(Widget child) => MaterialApp(
      theme: buildEnclavdTheme(),
      home: Scaffold(bottomNavigationBar: child),
    );

List<MethodCall> _mockHaptics(WidgetTester tester) {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call);
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

AppNavBar _bar({
  required ValueChanged<int> onSelected,
  required VoidCallback onProfile,
  int selected = 0,
  Set<int> badges = const {},
  String username = 'Developer',
}) {
  return AppNavBar(
    destinations: const [
      AppNavDestination(icon: FontAwesomeIcons.barsStaggered, label: 'Feed'),
      AppNavDestination(
          icon: FontAwesomeIcons.magnifyingGlass, label: 'Search'),
      AppNavDestination(icon: FontAwesomeIcons.globe, label: 'Domains'),
    ],
    selectedIndex: selected,
    badges: badges,
    avatar: const Icon(Icons.person, size: 30),
    profileLabel: username,
    profileColor: const Color(0xFFC084FC),
    onProfileTap: onProfile,
    onDestinationSelected: onSelected,
  );
}

void main() {
  testWidgets('avatar is the last item and opens the profile in place', (
    tester,
  ) async {
    var profileTaps = 0;
    var selected = 0;
    final haptics = _mockHaptics(tester);

    await tester.pumpWidget(
      _host(
        _bar(
          onSelected: (index) => selected = index,
          onProfile: () => profileTaps++,
        ),
      ),
    );

    final avatar = tester.getCenter(find.byIcon(Icons.person));
    final lastTab = tester.getCenter(find.text('Domains'));
    expect(avatar.dx, greaterThan(lastTab.dx));
    expect(find.text('Developer'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.person));
    await tester.pump();

    expect(profileTaps, 1);
    expect(selected, 0, reason: 'opening the profile is not a tab change');
    expect(haptics, hasLength(1));
    expect(haptics.single.arguments, 'HapticFeedbackType.lightImpact');
  });

  testWidgets('profile username is truncated instead of wrapping', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        _bar(
          username: 'AnExtremelyLongUsernameThatCannotPossiblyFit',
          onSelected: (_) {},
          onProfile: () {},
        ),
      ),
    );

    final username = tester.widget<Text>(
      find.text('AnExtremelyLongUsernameThatCannotPossiblyFit'),
    );
    expect(username.maxLines, 1);
    expect(username.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
  });

  testWidgets('destinations select and acknowledge with a light haptic', (
    tester,
  ) async {
    var selected = 0;
    final haptics = _mockHaptics(tester);

    await tester.pumpWidget(
      _host(_bar(onSelected: (index) => selected = index, onProfile: () {})),
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(selected, 1);
    expect(haptics, hasLength(1));
    expect(haptics.single.arguments, 'HapticFeedbackType.lightImpact');
  });

  testWidgets('destinations and avatar share the bar in equal slots', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(_bar(selected: 1, onSelected: (_) {}, onProfile: () {})),
    );
    await tester.pumpAndSettle();

    final feed = tester.getCenter(find.text('Feed')).dx;
    final search = tester.getCenter(find.text('Search')).dx;
    final domains = tester.getCenter(find.text('Domains')).dx;
    final avatar = tester.getCenter(find.byIcon(Icons.person)).dx;
    final gap = search - feed;
    expect(domains - search, closeTo(gap, 0.5));
    expect(avatar - domains, closeTo(gap, 0.5));
  });

  testWidgets('active pip slides under the selected destination', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(_bar(selected: 2, onSelected: (_) {}, onProfile: () {})),
    );
    await tester.pumpAndSettle();

    final pip = tester.getCenter(
      find.byKey(const ValueKey('nav-active-pip')),
    );
    final domains = tester.getCenter(find.text('Domains'));
    expect(pip.dx, closeTo(domains.dx, 0.5));
    expect(pip.dy, greaterThan(domains.dy));
  });

  testWidgets('unread badge only shows on the marked destination', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(_bar(onSelected: (_) {}, onProfile: () {}, badges: const {1})),
    );

    double dotScale(String label) => tester
        .widget<AnimatedScale>(find.byKey(ValueKey('nav-dot-$label')))
        .scale;

    expect(dotScale('Search'), 1);
    expect(dotScale('Feed'), 0);
    expect(dotScale('Domains'), 0);
  });
}
