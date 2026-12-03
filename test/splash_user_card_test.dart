import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:enclavd/api/auth_service.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/splash_user_card.dart';

void main() {
  const user = CurrentUser(
    id: 7,
    username: 'ada',
    profilePictureUrl: '/uploads/avatars/ada.png',
    rank: 'Sage',
    personalityType: 'INTJ',
    prestige: 42,
    isAdmin: false,
    dateCreated: '2024-11-20 10:00:00',
    banned: false,
    blockReason: '',
  );

  Future<void> pumpCard(
    WidgetTester tester,
    CurrentUser member, {
    Size size = const Size(360, 740),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildEnclavdTheme(light: true),
        home: Scaffold(body: SplashUserCard(user: member)),
      ),
    );
    await tester.pump();
  }

  testWidgets('card shows the cached identity and the two loaders',
      (tester) async {
    await pumpCard(tester, user);

    expect(find.text('ENCLAVD'), findsOneWidget);
    expect(find.text('ada'), findsOneWidget);
    expect(find.text('Sage'), findsOneWidget);
    expect(find.text('INTJ'), findsOneWidget);
    expect(find.text('MEMBER NO.'), findsOneWidget);
    expect(find.text('#0007'), findsOneWidget);
    expect(find.text('PRESTIGE'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('JOINED'), findsOneWidget);
    expect(find.text('Nov 20, 2024'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Loading...'), findsNothing);
  });

  testWidgets('card fits a phone-width splash without overflow',
      (tester) async {
    await pumpCard(tester, user);
    expect(tester.takeException(), isNull);

    final cardSize = tester.getSize(find.byType(SplashUserCard));
    expect(cardSize.width, lessThanOrEqualTo(360));
  });

  testWidgets('card fits a narrow 320dp phone without overflow',
      (tester) async {
    await pumpCard(tester, user, size: const Size(320, 640));
    expect(tester.takeException(), isNull);
    expect(find.text('Nov 20, 2024'), findsOneWidget);
  });

  testWidgets('card omits the personality chip when the type is unknown',
      (tester) async {
    await pumpCard(
      tester,
      const CurrentUser(
        id: 12,
        username: 'no-type',
        profilePictureUrl: '',
        rank: 'Member',
        personalityType: null,
        prestige: 0,
        isAdmin: false,
        dateCreated: '',
        banned: false,
        blockReason: '',
      ),
    );

    expect(find.text('INTJ'), findsNothing);
    expect(find.text('—'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
