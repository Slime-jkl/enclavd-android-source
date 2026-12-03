import 'package:flutter/material.dart';

import '../api/auth_service.dart';
import '../api/profile_service.dart' show formatJoinedDate;
import '../config/app_config.dart';
import '../theme/enclavd_theme.dart';
import 'enclavd_avatar.dart';
import 'personality_chip.dart';
import 'rank_badge.dart';

/// The member card shown on the cold-start splash. It is deliberately a
/// plain, synchronous widget: the only moving parts are the two loading
/// indicators, each isolated behind its own repaint boundary, so the card
/// never waits on the app's boot work to render.
class SplashUserCard extends StatelessWidget {
  const SplashUserCard({super.key, required this.user});

  final CurrentUser user;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final rankColor = palette.rankName(user.rank);
    final avatarUrl = resolveMediaUrl(
      AppConfig.apiBaseUrl,
      avatarPath: user.profilePictureUrl,
    );
    final joined = formatJoinedDate(user.dateCreated);
    final memberNo = '#${user.id.toString().padLeft(4, '0')}';

    final card = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              rankColor.withValues(alpha: palette.isLight ? 0.10 : 0.16),
              palette.card,
            ),
            palette.card,
            Color.alphaBlend(
              Colors.black.withValues(alpha: palette.isLight ? 0.02 : 0.22),
              palette.card,
            ),
          ],
          stops: const [0, 0.48, 1],
        ),
        border: Border.all(
          color: rankColor.withValues(alpha: palette.isLight ? 0.24 : 0.36),
        ),
        boxShadow: [
          BoxShadow(
            color:
                Colors.black.withValues(alpha: palette.isLight ? 0.10 : 0.45),
            blurRadius: 32,
            offset: const Offset(0, 18),
          ),
          BoxShadow(
            color: rankColor.withValues(alpha: palette.isLight ? 0.12 : 0.20),
            blurRadius: 48,
            spreadRadius: -14,
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _CardHeader(rank: user.rank),
            const SizedBox(height: 26),
            Center(
              child: _LoadingAvatar(
                url: avatarUrl,
                rank: user.rank,
                color: rankColor,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              user.username,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: rankColor,
                fontSize: 23,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                height: 1.1,
              ),
            ),
            if (user.personalityType != null &&
                user.personalityType!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Center(
                child: Transform.scale(
                  scale: 1.15,
                  child: PersonalityChip(type: user.personalityType!),
                ),
              ),
            ],
            const SizedBox(height: 22),
            Divider(height: 1, thickness: 1, color: palette.divider),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _CardStat(label: 'MEMBER NO.', value: memberNo),
                ),
                Expanded(
                  child: _CardStat(
                    label: 'PRESTIGE',
                    value: user.prestige.toString(),
                  ),
                ),
                Expanded(
                  child: _CardStat(
                    label: 'JOINED',
                    value: joined.isEmpty ? '—' : joined,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            _LoadingRule(color: rankColor),
          ],
        ),
      ),
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 352),
        child: Semantics(
          container: true,
          label: 'Welcome back, ${user.username}. Loading.',
          child: ExcludeSemantics(
            child: RepaintBoundary(child: card),
          ),
        ),
      ),
    );
  }
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.rank});

  final String rank;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final light = Theme.of(context).brightness == Brightness.light;
    return Row(
      children: [
        // default-logo.png is the white mark; its dark square twin ships
        // under the quote-widget name.
        Image.asset(
          light
              ? 'assets/images/quote-widget-logo-dark.png'
              : 'assets/images/default-logo.png',
          height: 21,
          filterQuality: FilterQuality.high,
        ),
        const SizedBox(width: 8),
        Text(
          'ENCLAVD',
          style: TextStyle(
            color: palette.textSecondary,
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.2,
          ),
        ),
        const Spacer(),
        RankBadge(rank: rank),
      ],
    );
  }
}

/// The avatar with a self-rotating progress ring. The ring animates inside
/// its own repaint boundary, so it stays smooth while the rest of the boot
/// work runs, and the card itself never rebuilds.
class _LoadingAvatar extends StatelessWidget {
  const _LoadingAvatar({
    required this.url,
    required this.rank,
    required this.color,
  });

  final String url;
  final String rank;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 124,
      height: 124,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: color.withValues(alpha: 0.16),
                  width: 2,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: RepaintBoundary(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                strokeCap: StrokeCap.round,
                color: color,
                backgroundColor: Colors.transparent,
              ),
            ),
          ),
          EnclavdAvatar(size: 100, url: url, rank: rank),
        ],
      ),
    );
  }
}

class _CardStat extends StatelessWidget {
  const _CardStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.textSecondary.withValues(alpha: 0.75),
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
            ),
          ),
        ),
      ],
    );
  }
}

class _LoadingRule extends StatelessWidget {
  const _LoadingRule({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      child: RepaintBoundary(
        child: SizedBox(
          height: 2.5,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              minHeight: 2.5,
              color: color,
              backgroundColor: color.withValues(alpha: 0.14),
            ),
          ),
        ),
      ),
    );
  }
}
