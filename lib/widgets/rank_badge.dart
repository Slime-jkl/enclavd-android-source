import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

/// The site's rank badge (getRankStyles()): rank icon + name pill.
class RankBadge extends StatelessWidget {
  const RankBadge({super.key, required this.rank});

  final String rank;

  static const Map<String, _RankBadgeStyle> _styles = {
    // badge_bg / badge_border / badge_text / icon (config/ranks.php).
    'SysOp': _RankBadgeStyle(
      label: 'SysOp',
      bg: Color(0xFF3B0764), // bg-purple-950
      border: Color(0xFF9333EA), // border-purple-600
      text: Color(0xFFE9D5FF), // text-purple-200
      icon: FontAwesomeIcons.code, // fa-code
    ),
    'Admin': _RankBadgeStyle(
      label: 'Admin',
      bg: Color(0xFF581C87), // bg-purple-900
      border: Color(0xFF9333EA), // border-purple-600
      text: Color(0xFFE9D5FF), // text-purple-200
      icon: FontAwesomeIcons.shieldHalved, // fa-shield-alt (FA6 name)
    ),
    'Officer': _RankBadgeStyle(
      label: 'Officer',
      bg: Color(0xFF581C87), // bg-purple-900
      border: Color(0xFF7E22CE), // border-purple-700
      text: Color(0xFFD8B4FE), // text-purple-300
      icon: FontAwesomeIcons.gavel, // fa-gavel
    ),
    'Founding Member': _RankBadgeStyle(
      label: 'Founding Member',
      bg: Color(0xFF111827), // bg-gray-900
      border: Color(0xFF374151), // border-gray-700
      text: Color(0xFFF3F4F6), // text-gray-100
      icon: FontAwesomeIcons.crown, // fa-crown
    ),
    'Custodian': _RankBadgeStyle(
      label: 'Custodian',
      bg: Color(0xFF581C87), // bg-purple-900
      border: Color(0xFF9333EA), // border-purple-600
      text: Color(0xFFE9D5FF), // text-purple-200
      icon: FontAwesomeIcons.userShield, // fa-user-shield
    ),
    'Apex': _RankBadgeStyle(
      label: 'Apex',
      bg: Color(0xFF030712), // bg-gray-950
      border: Color(0xFF1F2937), // border-gray-800
      text: Color(0xFFFFFFFF), // text-white
      icon: FontAwesomeIcons.gem, // fa-gem
    ),
    'Pillar': _RankBadgeStyle(
      label: 'Pillar',
      bg: Color(0xFF111827), // bg-gray-900
      border: Color(0xFF1F2937), // border-gray-800
      text: Color(0xFFF3F4F6), // text-gray-100
      icon: FontAwesomeIcons.monument, // fa-monument
    ),
    'Sage': _RankBadgeStyle(
      label: 'Sage',
      bg: Color(0xFF1F2937), // bg-gray-800
      border: Color(0xFF374151), // border-gray-700
      text: Color(0xFFF3F4F6), // text-gray-100
      icon: FontAwesomeIcons.featherPointed, // fa-feather-alt
    ),
    'Member': _RankBadgeStyle(
      label: 'Member',
      bg: Color(0xFF374151), // bg-gray-700
      border: Color(0xFF4B5563), // border-gray-600
      text: Color(0xFFF3F4F6), // text-gray-100
      icon: FontAwesomeIcons.user, // fa-user
    ),
    'Newcomer': _RankBadgeStyle(
      label: 'Newcomer',
      bg: Color(0xFF4B5563), // bg-gray-600
      border: Color(0xFF6B7280), // border-gray-500
      text: Color(0xFFF3F4F6), // text-gray-100
      icon: FontAwesomeIcons.seedling, // fa-seedling
    ),
    'Obsolete': _RankBadgeStyle(
      label: 'Obsolete',
      bg: Color(0xFF030712), // bg-gray-950
      border: Color(0xFF1F2937), // border-gray-800
      text: Color(0xFF4B5563), // text-gray-600
      icon: FontAwesomeIcons.skullCrossbones, // fa-skull-crossbones
    ),
    'Blocked': _RankBadgeStyle(
      // The site relabels Blocked as "Barred" on the badge.
      label: 'Barred',
      bg: Color(0xFF030712), // bg-gray-950
      border: Color(0xFF1F2937), // border-gray-800
      text: Color(0xFF4B5563), // text-gray-600
      icon: FontAwesomeIcons.ban, // fa-ban
    ),
  };

  /// The rank's Font Awesome glyph, shared by the badge and the ranks page.
  static FaIconData iconFor(String rank) =>
      (_styles[rank] ?? _styles['Member']!).icon;

  @override
  Widget build(BuildContext context) {
    final style = _styles[rank] ?? _styles['Member']!;
    return Container(
      // One fixed height for every rank, so a short label like "Member" is
      // exactly the same chip as "Founding Member" - different width, same
      // size and weight.
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(4), // rounded
        border: Border.all(color: style.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          FaIcon(style.icon, size: 9, color: style.text),
          const SizedBox(width: 3),
          Text(
            style.label,
            style: TextStyle(
              fontSize: 10,
              height: 1,
              fontWeight: FontWeight.w600, // font-medium
              color: style.text,
            ),
          ),
        ],
      ),
    );
  }
}

class _RankBadgeStyle {
  const _RankBadgeStyle({
    required this.label,
    required this.bg,
    required this.border,
    required this.text,
    required this.icon,
  });

  final String label;
  final Color bg;
  final Color border;
  final Color text;
  final FaIconData icon;
}
