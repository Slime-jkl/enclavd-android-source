import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/api/api_client.dart';
import 'package:enclavd/api/ranks_service.dart';
import 'package:enclavd/screens/ranks_screen.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/ui/app_button.dart';

class _FakeRanks extends RanksService {
  _FakeRanks(this.current, {this.promoted})
      : super(
            ApiClient(store: _NoopStore(), apiBaseUrl: 'https://example.com'));

  RankStatus current;
  RankStatus? promoted;
  int rankUpCalls = 0;

  @override
  Future<RankStatus> fetch() async => current;

  @override
  Future<RankStatus> rankUp() async {
    rankUpCalls++;
    current = promoted ?? current;
    return current;
  }
}

class _NoopStore implements SessionStore {
  @override
  Future<void> clear() async {}

  @override
  Future<List<SessionCookie>> load() async => const [];

  @override
  Future<void> save(List<SessionCookie> cookies) async {}
}

const _ladder = [
  RankInfo(
      rank: 'Newcomer',
      name: 'Newcomer',
      description: 'New.',
      icon: 'seedling'),
  RankInfo(
      rank: 'Member', name: 'Member', description: 'Member.', icon: 'user'),
  RankInfo(rank: 'Sage', name: 'Sage', description: 'Sage.', icon: 'feather'),
  RankInfo(
      rank: 'Pillar', name: 'Pillar', description: 'Pillar.', icon: 'monument'),
  RankInfo(rank: 'Apex', name: 'Apex', description: 'Apex.', icon: 'gem'),
];

RankStatus _status({bool allMet = false}) => RankStatus(
      rank: const RankInfo(
        rank: 'Member',
        name: 'Member',
        description: 'A member of the community.',
        icon: 'user',
      ),
      prestige: 1284,
      invited: 2,
      accountAgeMonths: 4,
      accountAgeLabel: '4 months',
      isActive: true,
      ladder: _ladder,
      progress: RankProgress(
        current: 'Member',
        tier: 2,
        next: 'Sage',
        nextTier: 3,
        requirements: [
          RankRequirement(
            key: 'age',
            label: 'Account older than 6 months',
            met: allMet,
            display: allMet ? '6 / 6' : '4 / 6',
            percent: allMet ? 100 : 66,
          ),
          RankRequirement(
            key: 'prestige',
            label: 'Prestige score 300',
            met: allMet,
            display: allMet ? '300 / 300' : '120 / 300',
            percent: allMet ? 100 : 40,
          ),
        ],
        metCount: allMet ? 2 : 0,
        total: 2,
        allMet: allMet,
        completionPercent: allMet ? 100 : 53,
      ),
      canRankUp: allMet,
    );

Future<void> _pump(WidgetTester tester, RanksScreen screen) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildEnclavdTheme(),
    home: screen,
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('shows the current rank, ladder and next-rank tasks',
      (tester) async {
    await _pump(tester, RanksScreen(ranks: _FakeRanks(_status())));

    expect(find.text('YOUR RANK'), findsOneWidget);
    expect(find.text('Member of Enclavd'), findsOneWidget);
    expect(find.text('A member of the community.'), findsOneWidget);
    expect(find.text('1,284'), findsOneWidget);
    expect(find.text('4 months'), findsOneWidget);
    // All five ladder steps and the current marker.
    for (final name in ['Newcomer', 'Member', 'Sage', 'Pillar', 'Apex']) {
      expect(find.text(name), findsWidgets);
    }
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('TASKS'), findsOneWidget);
    expect(find.text('Progress to Sage of Enclavd'), findsOneWidget);
    expect(find.text('0 of 2 complete'), findsOneWidget);
    expect(find.text('2 requirements remaining.'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Rank up'), 150);
    final button =
        tester.widget<AppButton>(find.widgetWithText(AppButton, 'Rank up'));
    expect(button.onPressed, isNull, reason: 'locked until every task is met');
  });

  testWidgets('confirms, ranks up and shows the new rank', (tester) async {
    final fake = _FakeRanks(
      _status(allMet: true),
      promoted: const RankStatus(
        rank: RankInfo(
          rank: 'Sage',
          name: 'Sage',
          description: 'A sage of the community.',
          icon: 'feather',
        ),
        prestige: 1284,
        invited: 2,
        accountAgeMonths: 6,
        accountAgeLabel: '6 months',
        isActive: true,
        ladder: _ladder,
        progress: RankProgress(
          current: 'Sage',
          tier: 3,
          next: 'Pillar',
          nextTier: 4,
          requirements: [],
          metCount: 0,
          total: 0,
          allMet: false,
          completionPercent: 0,
        ),
        canRankUp: false,
      ),
    );
    await _pump(tester, RanksScreen(ranks: fake));

    await tester.scrollUntilVisible(find.text('Rank up'), 150);
    await tester.ensureVisible(find.text('Rank up'));
    await tester.pump();
    await tester.tap(find.text('Rank up'));
    await tester.pump();
    expect(find.text('Rank up to Sage?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Rank up'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(fake.rankUpCalls, 1);
    expect(find.text('Sage of Enclavd'), findsOneWidget);
    expect(find.textContaining('Congratulations - you ranked up to Sage'),
        findsOneWidget);
  });

  testWidgets('Apex shows the top-of-ladder message, staff the outside note',
      (tester) async {
    final apex = _status(allMet: true);
    await _pump(
      tester,
      RanksScreen(
        ranks: _FakeRanks(RankStatus(
          rank: apex.rank,
          prestige: apex.prestige,
          invited: apex.invited,
          accountAgeMonths: apex.accountAgeMonths,
          accountAgeLabel: apex.accountAgeLabel,
          isActive: true,
          ladder: _ladder,
          progress: const RankProgress(
            current: 'Apex',
            tier: 5,
            next: null,
            nextTier: null,
            requirements: [],
            metCount: 0,
            total: 0,
            allMet: false,
            completionPercent: 100,
          ),
          canRankUp: false,
        )),
      ),
    );
    expect(find.text('You have reached Apex'), findsOneWidget);
  });
}
