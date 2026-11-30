import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/auth_service.dart'; // resolveMediaUrl
import '../api/domains_service.dart';
import '../api/social_service.dart';
import '../config/app_config.dart';
import '../services/sound_service.dart';
import '../theme/enclavd_theme.dart';
import '../utils/content_spans.dart'; // plainEmojiSpans
import '../utils/db_time.dart';
import '../utils/domain_icons.dart';
import 'enclavd_avatar.dart';
import 'enclavd_image.dart';
import 'shimmer.dart'; // ShimmerBox

/// A compact forum thread for the domains feed.
///
/// The row keeps the conversation in one column: author and community share
/// the identity line, the post reads as a single excerpt, and engagement
/// stays on the bottom line. A hairline, not a card, separates each thread.
class DomainThreadRow extends StatefulWidget {
  const DomainThreadRow({
    super.key,
    required this.thread,
    required this.onTap,
    this.social,
  });

  final DomainThread thread;
  final VoidCallback onTap;
  final SocialService? social;

  @override
  State<DomainThreadRow> createState() => _DomainThreadRowState();
}

class _DomainThreadRowState extends State<DomainThreadRow> {
  late int _likeCount;
  late bool _liked;
  bool _likeBusy = false;

  @override
  void initState() {
    super.initState();
    _likeCount = widget.thread.post.likeCount;
    _liked = widget.thread.post.userLiked;
  }

  Future<void> _toggleLike() async {
    final social = widget.social;
    if (social == null || _likeBusy) return;
    setState(() {
      _likeBusy = true;
      _liked = !_liked;
      _likeCount += _liked ? 1 : -1;
    });
    if (_liked) SoundService.instance.like();
    try {
      final result = await social.toggleLike(widget.thread.post.id);
      if (!mounted) return;
      setState(() {
        _liked = result.liked;
        _likeCount = result.likeCount;
        _likeBusy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _liked = !_liked;
        _likeCount += _liked ? 1 : -1;
        _likeBusy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final thread = widget.thread;
    final post = thread.post;
    final accent =
        context.enclavd.accentGlyph(domainColorFromHex(thread.domainColor));
    final created = relativeTime(post.createdAt);
    final hasLastReply =
        thread.lastReplyAt != null && thread.lastReplyUsername != null;
    final gallery = post.galleryImages;
    final mediaUrl = gallery.isEmpty
        ? null
        : resolveMediaUrl(
            AppConfig.apiBaseUrl,
            galleryName: gallery.first,
          );
    final hasMedia = mediaUrl != null;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: context.enclavd.divider.withValues(alpha: 0.55),
          ),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Row(
                  children: [
                    EnclavdAvatar(
                      size: 24,
                      url: resolveMediaUrl(
                        AppConfig.apiBaseUrl,
                        avatarPath: post.profilePictureUrl,
                      ),
                      rank: post.isBlocked ? 'Blocked' : post.rank,
                      square: true,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              post.username,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: post.isBlocked
                                    ? context.enclavd.rankName('Blocked')
                                    : context.enclavd.rankName(post.rank),
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '·',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: context.enclavd.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            created,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: context.enclavd.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 132),
                      child: _DomainMark(
                        icon: _threadIcon(thread),
                        name: thread.domainName,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Text.rich(
                  TextSpan(
                    children: plainEmojiSpans(
                      _excerpt(post.content),
                      emojiSize: 16,
                    ),
                  ),
                  maxLines: hasMedia ? 2 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.42,
                    color: context.enclavd.textPrimary,
                  ),
                ),
              ),
              if (mediaUrl != null) ...[
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _ThreadMedia(url: mediaUrl, count: gallery.length),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                child: Row(
                  children: [
                    _LikeButton(
                      liked: _liked,
                      count: _likeCount,
                      busy: _likeBusy,
                      onTap: _toggleLike,
                    ),
                    const SizedBox(width: 12),
                    FaIcon(
                      FontAwesomeIcons.solidCommentDots,
                      size: 12,
                      color: context.enclavd.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${post.commentCount}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.enclavd.textSecondary,
                      ),
                    ),
                    if (hasLastReply)
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 176),
                            child: _lastReply(thread),
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lastReply(DomainThread thread) {
    final blocked = thread.lastReplyActive == 'false';
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: 10.5, color: context.enclavd.textSecondary),
        children: [
          TextSpan(text: 'Last reply ${relativeTime(thread.lastReplyAt!)} @'),
          TextSpan(
            text: thread.lastReplyUsername!,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: blocked
                  ? context.enclavd.rankName('Blocked')
                  : context.enclavd.rankName(thread.lastReplyRank ?? 'Member'),
            ),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.end,
    );
  }
}

FaIconData _threadIcon(DomainThread thread) =>
    domainIconFor(thread.domainIcon, codePoint: thread.domainIconCode);

/// Community marker on the identity line.
class _DomainMark extends StatelessWidget {
  const _DomainMark({
    required this.icon,
    required this.name,
    required this.color,
  });

  final FaIconData icon;
  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FaIcon(icon, size: 11, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.15,
              color: context.enclavd.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

/// Inline like control. The heart is always the solid FA glyph; colour is the
/// only thing that changes when the viewer has liked the thread.
class _LikeButton extends StatelessWidget {
  const _LikeButton({
    required this.liked,
    required this.count,
    required this.busy,
    required this.onTap,
  });

  final bool liked;
  final int count;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color =
        liked ? context.enclavd.likeActive : context.enclavd.textSecondary;
    return Semantics(
      button: true,
      label: liked ? 'Remove like' : 'Like thread',
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 32),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(
                  FontAwesomeIcons.solidHeart,
                  size: 14,
                  color: color,
                ),
                const SizedBox(width: 5),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Media band for an image-led thread. It uses the feed width, inset from the
/// screen edges, with rounded corners; text rows keep the tighter reading
/// inset above and below.
class _ThreadMedia extends StatelessWidget {
  const _ThreadMedia({required this.url, required this.count});

  final String url;
  final int count;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            EnclavdImage(
              url,
              fit: BoxFit.cover,
              errorAsset: 'assets/images/no-image.jpg',
            ),
            if (count > 1)
              Positioned(
                right: 10,
                bottom: 10,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const FaIcon(
                          FontAwesomeIcons.solidImages,
                          size: 10,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '$count',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            height: 1,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _excerpt(String content) {
  final normalized =
      content.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (normalized.isEmpty) return '(no content)';
  return normalized.replaceAll(RegExp(r'\s+'), ' ');
}

/// Loading placeholder for [DomainThreadRow], matching the compact layout.
class DomainThreadRowSkeleton extends StatelessWidget {
  const DomainThreadRowSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: context.enclavd.divider.withValues(alpha: 0.55),
          ),
        ),
      ),
      child: const Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ShimmerBox(width: 24, height: 24, borderRadius: 6),
                SizedBox(width: 8),
                ShimmerBox(width: 92, height: 10),
                Spacer(),
                ShimmerBox(width: 58, height: 9),
              ],
            ),
            SizedBox(height: 10),
            ShimmerBox(width: double.infinity, height: 14),
            SizedBox(height: 6),
            ShimmerBox(width: double.infinity, height: 14),
            SizedBox(height: 6),
            ShimmerBox(width: 190, height: 14),
            SizedBox(height: 12),
            Row(
              children: [
                ShimmerBox(width: 38, height: 11),
                SizedBox(width: 14),
                ShimmerBox(width: 26, height: 10),
                Spacer(),
                ShimmerBox(width: 76, height: 9),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
