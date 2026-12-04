import 'api_client.dart';

/// A member the signed-in account has blocked. Blocks are mutual for
/// visibility: neither side sees the other's posts/comments in feeds or
/// search, and 1-on-1 messages are gated on the server.
class BlockedUser {
  const BlockedUser({
    required this.id,
    required this.username,
    required this.profilePictureUrl,
    required this.rank,
    required this.isActive,
    required this.createdAt,
  });

  final int id;
  final String username;
  final String profilePictureUrl;
  final String rank;
  final String isActive;
  final String createdAt;

  bool get isBanned => isActive == 'false';

  factory BlockedUser.fromJson(Map<String, dynamic> json) => BlockedUser(
        id: (json['user_id'] as num?)?.toInt() ??
            (json['id'] as num?)?.toInt() ??
            0,
        username: json['username'] as String? ?? '',
        profilePictureUrl: json['profile_picture_url'] as String? ??
            '/assets/default-avatar.png',
        rank: json['rank'] as String? ?? 'Member',
        isActive: json['is_active'] as String? ?? 'true',
        createdAt: json['created_at'] as String? ?? '',
      );
}

/// Wraps /api/v1/blocks (list / block / unblock).
class BlocksService {
  const BlocksService(this._api);

  final ApiClient _api;

  Future<List<BlockedUser>> list() async {
    final json = await _api.getJson('/api/v1/blocks');
    final raw = json['blocks'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(BlockedUser.fromJson)
        .toList(growable: false);
  }

  Future<void> block(int userId) async {
    await _api.postJson('/api/v1/blocks', {
      'action': 'block',
      'user_id': userId,
    });
  }

  Future<void> unblock(int userId) async {
    await _api.postJson('/api/v1/blocks', {
      'action': 'unblock',
      'user_id': userId,
    });
  }
}
