import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:enclavd/widgets/rank_badge.dart';

void main() {
  Future<void> pumpBadges(WidgetTester tester, List<String> ranks) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Wrap(
            children: [
              for (final rank in ranks) RankBadge(rank: rank),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('every rank renders its web label in the same pill height',
      (tester) async {
    const ranks = [
      'SysOp',
      'Admin',
      'Officer',
      'Founding Member',
      'Custodian',
      'Apex',
      'Pillar',
      'Sage',
      'Member',
      'Newcomer',
      'Obsolete',
    ];
    await pumpBadges(tester, ranks);

    for (final rank in ranks) {
      expect(find.text(rank), findsOneWidget);
    }
    final heights = List.generate(
      ranks.length,
      (i) => tester.getSize(find.byType(RankBadge).at(i)).height,
    );
    expect(heights.toSet(), {18.0});
  });

  testWidgets('blocked rank uses the site label Barred', (tester) async {
    await pumpBadges(tester, ['Blocked']);

    expect(find.text('Barred'), findsOneWidget);
    expect(find.text('Blocked'), findsNothing);
  });

  testWidgets('retired and unknown ranks fall back to a Member chip',
      (tester) async {
    await pumpBadges(tester, ['Labcoat', 'Nonsense']);

    expect(find.text('Member'), findsNWidgets(2));
    expect(find.text('Labcoat'), findsNothing);
  });
}
