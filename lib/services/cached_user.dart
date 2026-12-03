import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../api/auth_service.dart';

/// Last known identity of the signed-in member, persisted so the cold-start
/// splash can draw their card before the network answers.
///
/// Every failure is swallowed on purpose: a corrupt or missing cache must
/// never delay boot. The fallback is the plain brand loading screen.
class CachedUserStore {
  CachedUserStore._();

  static const String prefsKey = 'enclavd_cached_user_v1';

  static CurrentUser? fromPrefs(SharedPreferences prefs) {
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final user = CurrentUser.fromJson(Map<String, dynamic>.from(decoded));
      return user.id == 0 ? null : user;
    } catch (_) {
      return null;
    }
  }

  static Future<CurrentUser?> load() async {
    try {
      return fromPrefs(await SharedPreferences.getInstance());
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(CurrentUser user) async {
    if (user.id == 0) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode(user.toJson());
      // me() runs on several screens; only touch the disk when the identity
      // actually changed (rank, prestige, avatar...).
      if (prefs.getString(prefsKey) == payload) return;
      await prefs.setString(prefsKey, payload);
    } catch (_) {
      // Best effort only.
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsKey);
    } catch (_) {
      // Best effort only.
    }
  }
}
