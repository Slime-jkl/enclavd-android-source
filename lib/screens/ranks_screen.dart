import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../api/api_client.dart';
import '../api/ranks_service.dart';
import '../main.dart';
import '../services/analytics_service.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/error_view.dart';
import '../widgets/rank_badge.dart';
import '../widgets/ui/app_button.dart';
import '../widgets/ui/app_surface.dart';

/// The native version of the site's /ranks page: current rank, the five-step
/// community ladder and (when eligible) the tasks for the next rank.
class RanksScreen extends StatefulWidget {
  const RanksScreen({super.key, this.ranks});

  /// Injected for tests (the real screen resolves AppServices.current).
  final RanksService? ranks;

  @override
  State<RanksScreen> createState() => _RanksScreenState();
}

class _RanksScreenState extends State<RanksScreen> {
  AppServices? _services;

  bool _loading = true;
  bool _rankingUp = false;
  String? _error;
  RankStatus? _status;

  RanksService get _ranks => widget.ranks ?? _services!.ranks;

  @override
  void initState() {
    super.initState();
    trackScreen('/ranks');
    _load();
  }

  Future<void> _load() async {
    if (widget.ranks == null) {
      _services ??= AppServices.current ?? await AppServices.create();
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final status = await _ranks.fetch();
      if (!mounted) return;
      setState(() {
        _status = status;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load your rank.';
        _loading = false;
      });
    }
  }

  Future<void> _rankUp() async {
    final status = _status;
    final next = status?.progress?.next;
    if (status == null || next == null || _rankingUp) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.enclavd.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: context.enclavd.border),
        ),
        title: Text('Rank up to $next?'),
        content: Text(
          'This cannot be undone.',
          style: TextStyle(color: context.enclavd.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.enclavd.primaryButton,
              foregroundColor: context.enclavd.primaryButtonText,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Rank up'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _rankingUp = true);
    try {
      final updated = await _ranks.rankUp();
      if (!mounted) return;
      setState(() {
        _status = updated;
        _rankingUp = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Congratulations - you ranked up to '
            '${updated.rank.name}.'),
        duration: const Duration(seconds: 4),
      ));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _rankingUp = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _rankingUp = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Failed to rank up.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ranks')),
      body: SafeArea(child: _buildBody()),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }

    final status = _status!;
    return RefreshIndicator(
      color: context.enclavd.link,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Ranks reflect what you contribute to the community. '
                    'The more you give, the deeper your access.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: context.enclavd.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  _CurrentRankCard(status: status),
                  const SizedBox(height: 16),
                  Text(
                    'The ladder',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.enclavd.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _LadderCard(
                    status: status,
                    rankingUp: _rankingUp,
                    onRankUp: _rankUp,
                  ),
                  if (status.isTopOfLadder || status.isOutsideLadder) ...[
                    const SizedBox(height: 16),
                    _LadderNote(status: status),
                  ],
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CurrentRankCard extends StatelessWidget {
  const _CurrentRankCard({required this.status});

  final RankStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final rank = status.rank;
    return AppSurface(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: Center(
                  child: FaIcon(
                    RankBadge.iconFor(rank.rank),
                    size: 54,
                    color: palette.rankName(rank.rank),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        Text(
                          'YOUR RANK',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1,
                            color: palette.textSecondary,
                          ),
                        ),
                        if (status.progress != null)
                          Text(
                            '${rank.name} of Enclavd',
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.textSecondary,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rank.name,
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      rank.description,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const AppDivider(),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Prestige',
                  value: _formatCount(status.prestige),
                ),
              ),
              Expanded(
                child: _Stat(
                  label: 'Invited',
                  value: _formatCount(status.invited),
                ),
              ),
              Expanded(
                child: _Stat(
                  label: 'Account age',
                  value: status.accountAgeLabel,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style:
              TextStyle(fontSize: 10.5, color: context.enclavd.textSecondary),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: context.enclavd.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

enum _LadderState { done, current, locked, reference }

class _LadderCard extends StatelessWidget {
  const _LadderCard({
    required this.status,
    required this.rankingUp,
    required this.onRankUp,
  });

  final RankStatus status;
  final bool rankingUp;
  final VoidCallback onRankUp;

  @override
  Widget build(BuildContext context) {
    final progress = status.progress;
    final currentIndex = progress != null ? progress.tier - 1 : null;

    _LadderState stateFor(int index) {
      if (currentIndex == null) return _LadderState.reference;
      if (index < currentIndex) return _LadderState.done;
      if (index == currentIndex) return _LadderState.current;
      return _LadderState.locked;
    }

    int segmentPercent(int index) {
      if (currentIndex == null) return 0;
      if (index < currentIndex) return 100;
      if (index == currentIndex) return progress!.completionPercent;
      return 0;
    }

    return AppSurface(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < status.ladder.length; i++) ...[
                _LadderStep(
                  rank: status.ladder[i],
                  state: stateFor(i),
                ),
                if (i < status.ladder.length - 1)
                  Expanded(
                    child: _LadderConnector(percent: segmentPercent(i)),
                  ),
              ],
            ],
          ),
          if (progress != null && progress.next != null)
            _TasksSection(
              progress: progress,
              rankingUp: rankingUp,
              onRankUp: onRankUp,
            ),
        ],
      ),
    );
  }
}

class _LadderStep extends StatelessWidget {
  const _LadderStep({required this.rank, required this.state});

  final RankInfo rank;
  final _LadderState state;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final current = state == _LadderState.current;
    final locked = state == _LadderState.locked;
    final nameColor = locked ? palette.textSecondary : palette.textPrimary;
    return SizedBox(
      width: 46,
      child: Column(
        children: [
          SizedBox(
            width: 46,
            height: 46,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Opacity(
                  opacity: locked ? 0.4 : 1,
                  child: FaIcon(
                    RankBadge.iconFor(rank.rank),
                    size: current ? 40 : 29,
                    color: palette.rankName(rank.rank),
                  ),
                ),
                if (locked)
                  Positioned(
                    top: 1,
                    right: 1,
                    child: Container(
                      width: 15,
                      height: 15,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: palette.cardSecondary,
                        border: Border.all(color: palette.border),
                      ),
                      child: Center(
                        child: FaIcon(
                          FontAwesomeIcons.lock,
                          size: 7,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 14,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                rank.name,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: nameColor,
                ),
              ),
            ),
          ),
          if (current)
            Text(
              'Current',
              style: TextStyle(fontSize: 9, color: palette.link),
            )
          else
            const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class _LadderConnector extends StatelessWidget {
  const _LadderConnector({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: SizedBox(
          height: 2,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: context.enclavd.divider),
              if (percent > 0)
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: (percent.clamp(0, 100)) / 100,
                  child: ColoredBox(color: context.enclavd.link),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TasksSection extends StatelessWidget {
  const _TasksSection({
    required this.progress,
    required this.rankingUp,
    required this.onRankUp,
  });

  final RankProgress progress;
  final bool rankingUp;
  final VoidCallback onRankUp;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final next = progress.next!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        const AppDivider(),
        const SizedBox(height: 12),
        Text(
          'TASKS',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.4,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'Progress to $next of Enclavd',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${progress.completionPercent}%',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                Text(
                  '${progress.metCount} of ${progress.total} complete',
                  style: TextStyle(
                    fontSize: 11,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < progress.requirements.length; i++) ...[
          if (i > 0) const AppDivider(),
          _RequirementRow(requirement: progress.requirements[i]),
        ],
        const SizedBox(height: 12),
        if (!progress.allMet) ...[
          Text(
            '${progress.remaining} '
            '${progress.remaining == 1 ? 'requirement' : 'requirements'} remaining.',
            style: TextStyle(fontSize: 12, color: palette.textSecondary),
          ),
          const SizedBox(height: 10),
        ],
        AppButton(
          label: 'Rank up',
          icon: progress.allMet
              ? FontAwesomeIcons.arrowUp
              : FontAwesomeIcons.lock,
          variant: progress.allMet
              ? AppButtonVariant.primary
              : AppButtonVariant.secondary,
          loading: rankingUp,
          expand: true,
          onPressed: progress.allMet && !rankingUp ? onRankUp : null,
        ),
      ],
    );
  }
}

class _RequirementRow extends StatelessWidget {
  const _RequirementRow({required this.requirement});

  final RankRequirement requirement;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final met = requirement.met;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              requirement.label,
              style: TextStyle(
                fontSize: 13,
                height: 1.3,
                color: met ? palette.textSecondary : palette.textPrimary,
                fontWeight: met ? FontWeight.w400 : FontWeight.w500,
                decoration: met ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            requirement.display,
            style: TextStyle(
              fontSize: 12.5,
              color: met ? palette.textSecondary : palette.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _LadderNote extends StatelessWidget {
  const _LadderNote({required this.status});

  final RankStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final top = status.isTopOfLadder;
    return AppSurface(
      padding: const EdgeInsets.all(18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FaIcon(
            top ? FontAwesomeIcons.gem : RankBadge.iconFor(status.rank.rank),
            size: 42,
            color: palette.rankName(top ? 'Apex' : status.rank.rank),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  top
                      ? 'You have reached Apex'
                      : 'Your rank is outside the community ladder',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  top
                      ? 'The top of the community ladder. '
                          'There is nowhere higher to climb.'
                      : 'This rank is managed by the team. Self-service rank '
                          'ups are available to Newcomer, Member, Sage, '
                          'Pillar and Apex only.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _formatCount(int value) {
  final digits = (value < 0 ? -value : value).toString();
  final out = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}
