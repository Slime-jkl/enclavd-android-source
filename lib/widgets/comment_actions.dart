import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../theme/enclavd_theme.dart';

/// The like / reply / edit controls that sit under a comment body.
///
/// These used to hide behind a long press on the row, which nobody found.
/// They were then icon-only buttons crammed onto the header line, which made
/// the header noisy and the targets tiny. They are now small labelled actions
/// under the body, matching the website's comment footer.
///
/// Delete is deliberately absent: on your own comment it lives behind a long
/// press on the row (a blurred, single-comment menu) so a destructive action
/// is never one stray tap away from a comment you are just reading.
class CommentActionsBar extends StatelessWidget {
  const CommentActionsBar({
    super.key,
    required this.commentId,
    required this.isOwner,
    required this.onReply,
    required this.onEdit,
    this.likeCount = 0,
    this.liked = false,
    this.onLike,
  });

  /// Row id, only used to key the buttons so a test (or a host) can aim at
  /// the right row when several are on screen.
  final int commentId;
  final bool isOwner;
  final VoidCallback onReply;
  final VoidCallback onEdit;

  /// Comment likes. The button only renders when [onLike] is supplied, so
  /// read-only card variants keep their old three-action footer.
  final int likeCount;
  final bool liked;
  final VoidCallback? onLike;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Wrap(
      spacing: 12,
      children: [
        if (onLike != null)
          _likeButton(
            palette,
            liked,
            likeCount,
            onLike!,
          ),
        // Reply always: you can reply to your own comment too.
        _button(Key('comment-reply-$commentId'), FontAwesomeIcons.reply,
            'Reply', palette.textSecondary, onReply),
        if (isOwner)
          _button(Key('comment-edit-$commentId'), FontAwesomeIcons.pen, 'Edit',
              palette.textSecondary, onEdit),
      ],
    );
  }

  Widget _likeButton(
      EnclavdPalette palette, bool liked, int count, VoidCallback onTap) {
    final color = liked ? palette.likeActive : palette.textSecondary;
    final label = liked ? 'Unlike comment' : 'Like comment';
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: InkWell(
          key: Key('comment-like-$commentId'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(FontAwesomeIcons.solidHeart, size: 11, color: color),
                const SizedBox(width: 4),
                Text(
                  '$count',
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _button(
      Key key, FaIconData icon, String label, Color color, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(icon, size: 11, color: color),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
