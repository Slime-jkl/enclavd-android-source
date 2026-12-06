import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // HapticFeedback

import '../api/feed_service.dart'; // Post
import '../theme/enclavd_theme.dart';
import '../utils/db_time.dart';

/// What a long press on a post offers. Edit/delete only exist on your own
/// posts; the sheet opens for anyone so the timestamps stay reachable.
enum PostAction {
  edit,
  delete,
  report,
  block,
  unblock,
  less,
  hide,
  muteAuthor,
  why
}

/// Opens the post drawer: the post's id and stamps on top, the actions
/// below when there are any. Returns the chosen action, or null when the
/// sheet is dismissed.
Future<PostAction?> showPostActions(
  BuildContext context, {
  required Post post,
  bool canEdit = false,
  bool canDelete = false,
  bool canReport = false,
  bool canBlock = false,
  bool isBlocked = false,
  bool canTuneFeed = false,
  String? feedReason,
}) {
  // Same tick the comment menu gives: the press landed, something is coming.
  HapticFeedback.mediumImpact();
  return showModalBottomSheet<PostAction>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (_) => _PostActionsSheet(
      post: post,
      canEdit: canEdit,
      canDelete: canDelete,
      canReport: canReport,
      canBlock: canBlock,
      isBlocked: isBlocked,
      canTuneFeed: canTuneFeed,
      feedReason: feedReason,
    ),
  );
}

class _PostActionsSheet extends StatelessWidget {
  const _PostActionsSheet({
    required this.post,
    required this.canEdit,
    required this.canDelete,
    required this.canReport,
    required this.canBlock,
    required this.isBlocked,
    required this.canTuneFeed,
    required this.feedReason,
  });

  final Post post;
  final bool canEdit;
  final bool canDelete;
  final bool canReport;
  final bool canBlock;
  final bool isBlocked;
  final bool canTuneFeed;
  final String? feedReason;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final edited = post.editedAt;
    final hasActions = canEdit ||
        canDelete ||
        canReport ||
        canBlock ||
        canTuneFeed ||
        feedReason != null;
    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 8),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Post #${post.id}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Posted ${absoluteTime(post.createdAt)}',
                        style: TextStyle(
                            fontSize: 12, color: palette.textSecondary),
                      ),
                      if (edited != null && edited.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Edited ${absoluteTime(edited)}',
                          style: TextStyle(
                              fontSize: 12, color: palette.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
                if (hasActions)
                  Divider(height: 1, thickness: 1, color: palette.divider),
                if (canEdit)
                  _Action(
                    icon: FontAwesomeIcons.pen,
                    label: 'Edit post',
                    color: palette.textPrimary,
                    onTap: () => Navigator.of(context).pop(PostAction.edit),
                  ),
                if (canDelete)
                  _Action(
                    icon: FontAwesomeIcons.trashCan,
                    label: 'Delete post',
                    color: palette.likeActive,
                    onTap: () => Navigator.of(context).pop(PostAction.delete),
                  ),
                if (canReport)
                  _Action(
                    icon: FontAwesomeIcons.flag,
                    label: 'Report post',
                    color: palette.textPrimary,
                    onTap: () => Navigator.of(context).pop(PostAction.report),
                  ),
                if (feedReason != null)
                  _Action(
                    icon: FontAwesomeIcons.circleInfo,
                    label: 'Why this post?',
                    color: palette.textPrimary,
                    onTap: () => Navigator.of(context).pop(PostAction.why),
                  ),
                if (canTuneFeed)
                  _Action(
                    icon: FontAwesomeIcons.circleMinus,
                    label: 'Show less like this',
                    color: palette.textPrimary,
                    onTap: () => Navigator.of(context).pop(PostAction.less),
                  ),
                if (canTuneFeed)
                  _Action(
                    icon: FontAwesomeIcons.userSlash,
                    label: 'Mute @${post.username}',
                    color: palette.textPrimary,
                    onTap: () =>
                        Navigator.of(context).pop(PostAction.muteAuthor),
                  ),
                if (canTuneFeed)
                  _Action(
                    icon: FontAwesomeIcons.solidEyeSlash,
                    label: 'Hide this post',
                    color: palette.textPrimary,
                    onTap: () => Navigator.of(context).pop(PostAction.hide),
                  ),
                if (canBlock)
                  _Action(
                    icon: FontAwesomeIcons.ban,
                    label: isBlocked ? 'Unblock account' : 'Block account',
                    color: isBlocked ? palette.link : palette.error,
                    onTap: () => Navigator.of(context).pop(
                      isBlocked ? PostAction.unblock : PostAction.block,
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final FaIconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            FaIcon(icon, size: 14, color: color),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                  color: color, fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}
