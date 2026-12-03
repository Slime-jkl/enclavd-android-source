import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:enclavd/api/auth_service.dart';
import 'package:enclavd/services/cached_user.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('round-trips the card fields through shared preferences', () async {
    SharedPreferences.setMockInitialValues({});
    await CachedUserStore.save(user);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(CachedUserStore.prefsKey), isNotNull);

    final loaded = CachedUserStore.fromPrefs(prefs);
    expect(loaded, isNotNull);
    expect(loaded!.id, 7);
    expect(loaded.username, 'ada');
    expect(loaded.profilePictureUrl, '/uploads/avatars/ada.png');
    expect(loaded.rank, 'Sage');
    expect(loaded.personalityType, 'INTJ');
    expect(loaded.prestige, 42);
    expect(loaded.dateCreated, '2024-11-20 10:00:00');
    expect(loaded.banned, isFalse);
  });

  test('preserves the banned flag through the cache', () async {
    SharedPreferences.setMockInitialValues({});
    await CachedUserStore.save(
      const CurrentUser(
        id: 9,
        username: 'banned',
        profilePictureUrl: '',
        rank: 'Blocked',
        personalityType: null,
        prestige: 0,
        isAdmin: false,
        dateCreated: '',
        banned: true,
        blockReason: 'Rule 1',
      ),
    );

    final loaded = CachedUserStore.fromPrefs(
      await SharedPreferences.getInstance(),
    );
    expect(loaded, isNotNull);
    expect(loaded!.banned, isTrue);
    expect(loaded.blockReason, 'Rule 1');
  });

  test('ignores corrupt and empty caches', () async {
    SharedPreferences.setMockInitialValues(
      {CachedUserStore.prefsKey: '{not json'},
    );
    expect(
      CachedUserStore.fromPrefs(await SharedPreferences.getInstance()),
      isNull,
    );

    SharedPreferences.setMockInitialValues({});
    expect(await CachedUserStore.load(), isNull);
  });

  test('clear removes the cached card', () async {
    SharedPreferences.setMockInitialValues({});
    await CachedUserStore.save(user);
    await CachedUserStore.clear();

    expect(await CachedUserStore.load(), isNull);
  });
}
