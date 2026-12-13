import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../api/auth_service.dart'; // resolveMediaUrl
import '../api/discover_service.dart';
import '../api/social_service.dart';
import '../config/app_config.dart';
import '../theme/enclavd_theme.dart';
import '../utils/db_time.dart';
import 'enclavd_avatar.dart';
import 'personality_chip.dart';
import 'ui/app_surface.dart';

/// Left-hand rail for the wide (desktop) feed: the website's "Popular
/// hashtags" and "Top prestige" columns.
class FeedDiscoverRail extends StatelessWidget {
  const FeedDiscoverRail({
    super.key,
    required this.data,
    required this.onOpenProfile,
    required this.onOpenHashtag,
  });

  /// Rail payload; null while it loads or when the endpoint is missing.
  final DiscoverData? data;

  final ValueChanged<int> onOpenProfile;
  final ValueChanged<String> onOpenHashtag;

  @override
  Widget build(BuildContext context) {
    final rail = data;
    return _RailList(
      cards: [
        if (rail != null && rail.hashtags.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.hashtag,
            title: 'Popular hashtags',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tag in rail.hashtags)
                    _TagChip(
                      tag: tag.tag,
                      onTap: () => onOpenHashtag(tag.tag),
                    ),
                ],
              ),
            ),
          ),
        if (rail != null && rail.prestige.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.crown,
            title: 'Top prestige',
            child: _peopleList(
              rail.prestige
                  .map((u) => _RailPerson(
                        id: u.id,
                        username: u.username,
                        avatarPath: u.profilePictureUrl,
                        rank: u.rank,
                        personalityType: u.personalityType,
                        trailing: _PrestigeScore(prestige: u.prestige),
                      ))
                  .toList(),
              onOpenProfile,
            ),
          ),
      ],
    );
  }
}

/// Right-hand rail: the feed's follow suggestions and the website's
/// "Newest members" column.
///
/// Both rails borrow the website's side columns without changing the app's
/// own card language. Cards come and go with the data, so a server that
/// predates `api/v1/discover.php` simply yields no rail.
class FeedSuggestionsRail extends StatelessWidget {
  const FeedSuggestionsRail({
    super.key,
    required this.data,
    required this.suggestions,
    required this.onOpenProfile,
    required this.onFollowSuggestion,
    this.busyUserId,
    this.compact = false,
  });

  /// Rail payload; null while it loads or when the endpoint is missing.
  final DiscoverData? data;

  /// Follow suggestions the feed already loaded for the mobile header,
  /// surfaced here instead when the rail is visible.
  final List<SuggestedUser> suggestions;

  final ValueChanged<int> onOpenProfile;
  final ValueChanged<SuggestedUser> onFollowSuggestion;

  /// User id whose follow button is mid-request.
  final int? busyUserId;

  /// 25% rail on tablets: use icon-only follow buttons so usernames fit.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final rail = data;
    return _RailList(
      cards: [
        if (suggestions.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.userPlus,
            title: 'Suggestions',
            child: _peopleList(
              suggestions
                  .map(
                    (s) => _RailPerson(
                      id: s.id,
                      username: s.username,
                      avatarPath: s.profilePictureUrl,
                      rank: s.rank,
                      note: _noteFor(s),
                      trailing: _FollowPill(
                        label: s.followLabel,
                        busy: busyUserId == s.id,
                        iconOnly: compact,
                        onPressed: () => onFollowSuggestion(s),
                      ),
                    ),
                  )
                  .toList(),
              onOpenProfile,
            ),
          ),
        if (rail != null && rail.members.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.userGraduate,
            title: 'Newest members',
            child: _peopleList(
              rail.members
                  .map((u) => _RailPerson(
                        id: u.id,
                        username: u.username,
                        avatarPath: u.profilePictureUrl,
                        rank: u.rank,
                        personalityType: u.personalityType,
                        trailing: _AgoStamp(date: u.dateCreated),
                      ))
                  .toList(),
              onOpenProfile,
            ),
          ),
      ],
    );
  }
}

/// Tablet middle-break sidebar: the right-hand Suggestions / Newest cards
/// with the left-hand Popular hashtags / Top prestige cards stacked below.
class FeedTabletRail extends StatelessWidget {
  const FeedTabletRail({
    super.key,
    required this.data,
    required this.suggestions,
    required this.onOpenProfile,
    required this.onOpenHashtag,
    required this.onFollowSuggestion,
    this.busyUserId,
  });

  final DiscoverData? data;
  final List<SuggestedUser> suggestions;
  final ValueChanged<int> onOpenProfile;
  final ValueChanged<String> onOpenHashtag;
  final ValueChanged<SuggestedUser> onFollowSuggestion;
  final int? busyUserId;

  @override
  Widget build(BuildContext context) {
    final rail = data;
    return _RailList(
      cards: [
        if (suggestions.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.userPlus,
            title: 'Suggestions',
            child: _peopleList(
              suggestions
                  .map(
                    (s) => _RailPerson(
                      id: s.id,
                      username: s.username,
                      avatarPath: s.profilePictureUrl,
                      rank: s.rank,
                      note: _noteFor(s),
                      trailing: _FollowPill(
                        label: s.followLabel,
                        busy: busyUserId == s.id,
                        onPressed: () => onFollowSuggestion(s),
                      ),
                    ),
                  )
                  .toList(),
              onOpenProfile,
            ),
          ),
        if (rail != null && rail.members.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.userGraduate,
            title: 'Newest members',
            child: _peopleList(
              rail.members
                  .map((u) => _RailPerson(
                        id: u.id,
                        username: u.username,
                        avatarPath: u.profilePictureUrl,
                        rank: u.rank,
                        personalityType: u.personalityType,
                        trailing: _AgoStamp(date: u.dateCreated),
                      ))
                  .toList(),
              onOpenProfile,
            ),
          ),
        if (rail != null && rail.hashtags.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.hashtag,
            title: 'Popular hashtags',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tag in rail.hashtags)
                    _TagChip(
                      tag: tag.tag,
                      onTap: () => onOpenHashtag(tag.tag),
                    ),
                ],
              ),
            ),
          ),
        if (rail != null && rail.prestige.isNotEmpty)
          _RailCard(
            icon: FontAwesomeIcons.crown,
            title: 'Top prestige',
            child: _peopleList(
              rail.prestige
                  .map((u) => _RailPerson(
                        id: u.id,
                        username: u.username,
                        avatarPath: u.profilePictureUrl,
                        rank: u.rank,
                        personalityType: u.personalityType,
                        trailing: _PrestigeScore(prestige: u.prestige),
                      ))
                  .toList(),
              onOpenProfile,
            ),
          ),
      ],
    );
  }
}

/// Scrollable stack of rail cards, or nothing at all when there is no data.
class _RailList extends StatelessWidget {
  const _RailList({required this.cards});

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) return const SizedBox.shrink();
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 24),
      itemCount: cards.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, index) => cards[index],
    );
  }
}

/// "Follows you" / "N mutual" hint under a suggestion, when there is one.
String? _noteFor(SuggestedUser user) {
  if (user.theyFollow) return 'Follows you';
  if (user.mutualCount > 0) {
    return user.mutualCount == 1 ? '1 mutual' : '${user.mutualCount} mutual';
  }
  return null;
}

Widget _peopleList(List<_RailPerson> people, ValueChanged<int> onOpenProfile) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < people.length; i++) ...[
        if (i > 0) const AppDivider(),
        _PersonTile(person: people[i], onTap: onOpenProfile),
      ],
    ],
  );
}

/// One rail account row: avatar, name (rank-tinted), optional note and
/// optional trailing action (the follow button).
class _RailPerson {
  const _RailPerson({
    required this.id,
    required this.username,
    required this.rank,
    this.avatarPath,
    this.personalityType,
    this.note,
    this.trailing,
  });

  final int id;
  final String username;
  final String rank;
  final String? avatarPath;
  final String? personalityType;
  final String? note;
  final Widget? trailing;
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.person, required this.onTap});

  final _RailPerson person;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.enclavd;
    return InkWell(
      onTap: () => onTap(person.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            EnclavdAvatar(
              size: 32,
              url: resolveMediaUrl(AppConfig.apiBaseUrl,
                  avatarPath: person.avatarPath),
              rank: person.rank,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          person.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                            color: theme.rankName(person.rank),
                          ),
                        ),
                      ),
                      if (person.personalityType != null) ...[
                        const SizedBox(width: 5),
                        PersonalityChip(type: person.personalityType!),
                      ],
                    ],
                  ),
                  if (person.note != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      person.note!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        color: theme.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (person.trailing != null) ...[
              const SizedBox(width: 8),
              person.trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Compact prestige score: star + number, right-aligned in the rail row.
class _PrestigeScore extends StatelessWidget {
  const _PrestigeScore({required this.prestige});

  final int prestige;

  @override
  Widget build(BuildContext context) {
    final theme = context.enclavd;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FaIcon(
          FontAwesomeIcons.solidStar,
          size: 9,
          color: theme.textSecondary,
        ),
        const SizedBox(width: 3),
        Text(
          '$prestige',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: theme.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// "N ago" signup stamp for Newest members (empty when the server predates it).
class _AgoStamp extends StatelessWidget {
  const _AgoStamp({required this.date});

  final String? date;

  @override
  Widget build(BuildContext context) {
    final label = _agoLabel(date);
    if (label == null) return const SizedBox.shrink();
    return Text(
      label,
      style: TextStyle(
        fontSize: 11,
        color: context.enclavd.textSecondary,
      ),
    );
  }
}

String? _agoLabel(String? dbDateTime) {
  if (dbDateTime == null || dbDateTime.trim().isEmpty) return null;
  final parsed = parseDbTime(dbDateTime);
  if (parsed == null) return null;
  final diff = DateTime.now().difference(parsed);
  if (diff.inSeconds < 60) return 'now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 30) return '${diff.inDays}d ago';
  if (diff.inDays < 365) return '${diff.inDays ~/ 30}mo ago';
  return '${diff.inDays ~/ 365}y ago';
}

/// Compact follow button for the rail (blue primary, same scheme as the
/// feed's suggestion cards but sized to sit inline).
class _FollowPill extends StatelessWidget {
  const _FollowPill({
    required this.label,
    required this.busy,
    required this.onPressed,
    this.iconOnly = false,
  });

  final String label;
  final bool busy;
  final bool iconOnly;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = context.enclavd;
    final following = label.toLowerCase().startsWith('following');
    if (iconOnly) {
      return Tooltip(
        message: label,
        child: Semantics(
          button: true,
          label: label,
          child: SizedBox(
            height: 22,
            width: 30,
            child: TextButton(
              onPressed: busy ? null : onPressed,
              style: TextButton.styleFrom(
                foregroundColor: theme.primaryButtonText,
                backgroundColor: theme.primaryButton,
                disabledForegroundColor:
                    theme.primaryButtonText.withValues(alpha: 0.6),
                disabledBackgroundColor:
                    theme.primaryButton.withValues(alpha: 0.6),
                padding: EdgeInsets.zero,
                minimumSize: const Size(30, 22),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                ),
              ),
              child: busy
                  ? SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: theme.primaryButtonText,
                      ),
                    )
                  : FaIcon(
                      following
                          ? FontAwesomeIcons.userCheck
                          : FontAwesomeIcons.userPlus,
                      size: 11,
                    ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 22,
      child: TextButton(
        onPressed: busy ? null : onPressed,
        style: TextButton.styleFrom(
          foregroundColor: theme.primaryButtonText,
          backgroundColor: theme.primaryButton,
          disabledForegroundColor:
              theme.primaryButtonText.withValues(alpha: 0.6),
          disabledBackgroundColor: theme.primaryButton.withValues(alpha: 0.6),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 22),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(7),
          ),
          textStyle: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
        ),
        child: busy
            ? SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: theme.primaryButtonText,
                ),
              )
            : Text(label, maxLines: 1),
      ),
    );
  }
}

/// A hashtag as a pill; taps through to the hashtag feed.
class _TagChip extends StatelessWidget {
  const _TagChip({required this.tag, required this.onTap});

  final String tag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.enclavd;
    return Material(
      color: theme.cardSecondary,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: theme.border),
          ),
          child: Text(
            _label(tag),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.2,
              fontWeight: FontWeight.w500,
              color: theme.link,
            ),
          ),
        ),
      ),
    );
  }

  /// The website trims long tag names; an ellipsis keeps one chip per
  /// line instead of a mid-word wrap.
  String _label(String tag) =>
      tag.length <= 18 ? '#$tag' : '#${tag.substring(0, 18)}…';
}

/// Rail card chrome: icon + title header, divider, then the widget body.
class _RailCard extends StatelessWidget {
  const _RailCard({
    required this.icon,
    required this.title,
    required this.child,
  });

  final FaIconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = context.enclavd;
    return AppSurface(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                FaIcon(icon, size: 12, color: theme.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: theme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const AppDivider(),
          child,
        ],
      ),
    );
  }
}
