import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../api/articles_service.dart';
import '../api/messages_service.dart'; // parseDbTime (DB UTC wall-clock)
import '../config/app_config.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/enclavd_image.dart';
import 'pinned_badge.dart';

class ArticleCard extends StatelessWidget {
  const ArticleCard({
    super.key,
    required this.article,
    required this.onTap,
    this.margin = const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
  });

  final ArticleSummary article;
  final VoidCallback onTap;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final a = article;
    final cover = a.coverUrl(AppConfig.apiBaseUrl);
    return Padding(
      padding: margin,
      child: Material(
        color: context.enclavd.card,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cover != null)
                Stack(
                  children: [
                    // EnclavdImage must not get width: double.infinity
                    // itself (cacheWidth math would .ceil() Infinity).
                    SizedBox(
                      width: double.infinity,
                      height: 170,
                      child: EnclavdImage(
                        cover,
                        fit: BoxFit.cover,
                        errorAsset: 'assets/images/no-image.jpg',
                      ),
                    ),
                    if (a.pinned)
                      const Positioned(top: 10, left: 10, child: PinnedBadge()),
                  ],
                )
              else if (a.pinned)
                const Padding(
                  padding: EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: Align(
                      alignment: Alignment.centerLeft, child: PinnedBadge()),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: context.enclavd.textPrimary,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        EnclavdAvatar(
                          size: 18,
                          url: a.avatarUrl(AppConfig.apiBaseUrl),
                          rank: a.rank,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            a.authorUsername,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12,
                                color: context.enclavd.textSecondary),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text('-',
                            style: TextStyle(
                                fontSize: 11,
                                color: context.enclavd.textSecondary)),
                        const SizedBox(width: 6),
                        Text(_formatDate(a.publishedDate),
                            style: TextStyle(
                                fontSize: 12,
                                color: context.enclavd.textSecondary)),
                        const SizedBox(width: 6),
                        Text('-',
                            style: TextStyle(
                                fontSize: 11,
                                color: context.enclavd.textSecondary)),
                        const SizedBox(width: 6),
                        FaIcon(FontAwesomeIcons.eye,
                            size: 11, color: context.enclavd.textSecondary),
                        const SizedBox(width: 4),
                        Text(_formatViews(a.views),
                            style: TextStyle(
                                fontSize: 12,
                                color: context.enclavd.textSecondary)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatDate(String dbUtc) {
  final t = parseDbTime(dbUtc);
  if (t == null) return '';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[t.month - 1]} ${t.day}, ${t.year}';
}

String _formatViews(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}
