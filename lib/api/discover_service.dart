import 'api_client.dart';

/// One entry of the website's "Popular Hashtags" rail widget.
class PopularTag {
  const PopularTag({required this.tag, required this.count});

  /// Tag text without the leading '#'.
  final String tag;

  /// How many posts carry the tag (drives the ordering server-side).
  final int count;

  factory PopularTag.fromJson(Map<String, dynamic> json) => PopularTag(
        tag: (json['tag'] as String? ?? '').trim(),
        count: (json['count'] as num?)?.toInt() ?? 0,
      );
}

/// A compact account row (Top Prestige / Newest Members).
class MiniProfile {
  const MiniProfile({
    required this.id,
    required this.username,
    required this.profilePictureUrl,
    required this.rank,
    required this.isActive,
    this.personalityType,
    this.prestige = 0,
    this.dateCreated,
  });

  final int id;
  final String username;
  final String? profilePictureUrl;
  final String rank;
  final bool isActive;
  final String? personalityType;

  /// Reputation score (Top Prestige ranking).
  final int prestige;

  /// Signup timestamp (Newest Members "N ago" stamp).
  final String? dateCreated;

  factory MiniProfile.fromJson(Map<String, dynamic> json) => MiniProfile(
        id: (json['id'] as num?)?.toInt() ?? 0,
        username: json['username'] as String? ?? '',
        profilePictureUrl: json['profile_picture_url'] as String?,
        rank: json['rank'] as String? ?? 'Member',
        isActive: (json['is_active'] as String? ?? 'true') == 'true',
        personalityType: json['personality_type'] as String?,
        prestige: (json['prestige'] as num?)?.toInt() ?? 0,
        dateCreated: json['date_created'] as String?,
      );
}

/// Everything the desktop feed rail shows, in one round trip.
class DiscoverData {
  const DiscoverData({
    this.hashtags = const [],
    this.prestige = const [],
    this.members = const [],
  });

  final List<PopularTag> hashtags;
  final List<MiniProfile> prestige;
  final List<MiniProfile> members;

  bool get isEmpty => hashtags.isEmpty && prestige.isEmpty && members.isEmpty;

  factory DiscoverData.fromJson(Map<String, dynamic> json) => DiscoverData(
        hashtags: [
          for (final t in json['hashtags'] as List<dynamic>? ?? const [])
            if (t is Map<String, dynamic>) PopularTag.fromJson(t),
        ],
        prestige: [
          for (final u in json['prestige'] as List<dynamic>? ?? const [])
            if (u is Map<String, dynamic>) MiniProfile.fromJson(u),
        ],
        members: [
          for (final u in json['members'] as List<dynamic>? ?? const [])
            if (u is Map<String, dynamic>) MiniProfile.fromJson(u),
        ],
      );
}

/// GET /api/v1/discover - the website's feed rail widgets as JSON.
///
/// The rail only exists on wide layouts, and a server without the
/// endpoint answers 404, so callers treat a failure as "no rail"
/// rather than an error state.
class DiscoverService {
  DiscoverService(this._api);

  final ApiClient _api;

  Future<DiscoverData> fetch() async =>
      DiscoverData.fromJson(await _api.getJson('/api/v1/discover'));
}
