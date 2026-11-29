import 'api_client.dart';

/// One rank in the community ladder (api/v1/ranks.php).
class RankInfo {
  const RankInfo({
    required this.rank,
    required this.name,
    required this.description,
    required this.icon,
  });

  final String rank;
  final String name;
  final String description;

  /// Font Awesome class without the `fa-` prefix (e.g. "gem").
  final String icon;

  factory RankInfo.fromJson(Map<String, dynamic> json) => RankInfo(
        rank: json['rank'] as String? ?? '',
        name: json['name'] as String? ?? '',
        description: json['description'] as String? ?? '',
        icon: json['icon'] as String? ?? '',
      );
}

/// One requirement on the way to the next rank.
class RankRequirement {
  const RankRequirement({
    required this.key,
    required this.label,
    required this.met,
    required this.display,
    required this.percent,
  });

  final String key;
  final String label;
  final bool met;
  final String display;
  final int percent;

  factory RankRequirement.fromJson(Map<String, dynamic> json) =>
      RankRequirement(
        key: json['key'] as String? ?? '',
        label: json['label'] as String? ?? '',
        met: json['met'] == true,
        display: json['display'] as String? ?? '',
        percent: (json['percent'] as num?)?.toInt() ?? 0,
      );
}

/// The viewer's position on the ladder and the tasks for the next rank.
class RankProgress {
  const RankProgress({
    required this.current,
    required this.tier,
    required this.next,
    required this.nextTier,
    required this.requirements,
    required this.metCount,
    required this.total,
    required this.allMet,
    required this.completionPercent,
  });

  final String current;
  final int tier;
  final String? next;
  final int? nextTier;
  final List<RankRequirement> requirements;
  final int metCount;
  final int total;
  final bool allMet;
  final int completionPercent;

  int get remaining => total - metCount > 0 ? total - metCount : 0;

  factory RankProgress.fromJson(Map<String, dynamic> json) => RankProgress(
        current: json['current'] as String? ?? '',
        tier: (json['tier'] as num?)?.toInt() ?? 0,
        next: json['next'] as String?,
        nextTier: (json['next_tier'] as num?)?.toInt(),
        requirements: (json['requirements'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(RankRequirement.fromJson)
            .toList(),
        metCount: (json['met_count'] as num?)?.toInt() ?? 0,
        total: (json['total'] as num?)?.toInt() ?? 0,
        allMet: json['all_met'] == true,
        completionPercent: (json['completion_percent'] as num?)?.toInt() ?? 0,
      );
}

/// The whole ranks screen payload: current rank, ladder and progress.
class RankStatus {
  const RankStatus({
    required this.rank,
    required this.prestige,
    required this.invited,
    required this.accountAgeMonths,
    required this.accountAgeLabel,
    required this.isActive,
    required this.ladder,
    required this.progress,
    required this.canRankUp,
  });

  final RankInfo rank;
  final int prestige;
  final int invited;
  final int accountAgeMonths;
  final String accountAgeLabel;
  final bool isActive;
  final List<RankInfo> ladder;
  final RankProgress? progress;
  final bool canRankUp;

  bool get isTopOfLadder => progress != null && progress!.next == null;
  bool get isOutsideLadder => progress == null;

  factory RankStatus.fromJson(Map<String, dynamic> json) {
    final rawRank = json['rank'];
    if (rawRank is! Map<String, dynamic>) {
      throw const ApiException('Invalid ranks response');
    }
    return RankStatus(
      rank: RankInfo.fromJson(rawRank),
      prestige: (json['prestige'] as num?)?.toInt() ?? 0,
      invited: (json['invited'] as num?)?.toInt() ?? 0,
      accountAgeMonths: (json['account_age_months'] as num?)?.toInt() ?? 0,
      accountAgeLabel: json['account_age_label'] as String? ?? '',
      isActive: json['is_active'] != false,
      ladder: (json['ladder'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(RankInfo.fromJson)
          .toList(),
      progress: json['progress'] is Map<String, dynamic>
          ? RankProgress.fromJson(json['progress'] as Map<String, dynamic>)
          : null,
      canRankUp: json['can_rank_up'] == true,
    );
  }
}

/// Reads the community ladder and performs the self-service rank up.
class RanksService {
  RanksService(this._api);

  final ApiClient _api;

  Future<RankStatus> fetch() async {
    final json = await _api.getJson('/api/v1/ranks');
    return RankStatus.fromJson(json);
  }

  /// Promotes the viewer one rung. The server re-checks every requirement,
  /// so an out-of-date client gets a plain-language error instead.
  Future<RankStatus> rankUp() async {
    final json = await _api.postJson('/api/v1/ranks', {'action': 'rank_up'});
    return RankStatus.fromJson(json);
  }
}
