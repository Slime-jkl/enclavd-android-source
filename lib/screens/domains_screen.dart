import 'dart:async';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../api/domains_service.dart';
import '../api/social_service.dart';
import '../theme/enclavd_theme.dart';
import '../utils/domain_icons.dart';
import '../widgets/domain_thread_row.dart';
import '../widgets/shimmer.dart';
import '../widgets/ui/app_motion.dart';
import 'domain_thread_screen.dart';

/// The Domains tab: a community rail and the latest threads across the
/// forum. A domain owns its subdomains, so picking one narrows the feed
/// to that branch; the rail keeps the whole forum one tap away.
class DomainsScreen extends StatefulWidget {
  const DomainsScreen({
    super.key,
    required this.domains,
    this.social,
    this.threadBuilder,
  });

  final DomainsService domains;
  final SocialService? social;

  /// Test seam: replaces the pushed thread screen.
  final Widget Function(DomainThread thread)? threadBuilder;

  @override
  State<DomainsScreen> createState() => _DomainsScreenState();
}

class _DomainsScreenState extends State<DomainsScreen> {
  List<DomainCategory> _roots = const [];
  Map<int, DomainCategory> _index = const {};
  Map<int, List<DomainCategory>> _children = const {};
  bool _chipsLoaded = false;
  int _chipAttempt = 0;

  /// One community at a time: the id of the selected domain, or null for
  /// the whole forum. The API feed expands a domain to its subtree.
  int? _activeDomainId;

  final List<DomainThread> _threads = [];
  final _scrollController = ScrollController();
  bool _loading = false;
  bool _initialLoadDone = false;
  bool _hasMore = false;
  int _offset = 0;
  int _total = 0;
  int _requestId = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadChips();
    _loadFeed(reset: true);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  DomainCategory? get _active =>
      _activeDomainId == null ? null : _index[_activeDomainId];

  /// The root of the selected branch. Null when the whole forum is shown.
  DomainCategory? get _activeRoot {
    var node = _active;
    if (node == null) return null;
    var guard = 0;
    while (node!.parent != null && guard++ < 8) {
      final parent = _index[node.parent!];
      if (parent == null) break;
      node = parent;
    }
    return node;
  }

  List<DomainCategory> get _activeSiblings {
    final root = _activeRoot;
    if (root == null) return const [];
    return _children[root.id] ?? const [];
  }

  Future<void> _loadChips() async {
    try {
      final flat = await widget.domains.board();
      final index = <int, DomainCategory>{for (final c in flat) c.id: c};
      final children = <int, List<DomainCategory>>{};
      final roots = <DomainCategory>[];
      for (final c in flat) {
        final parent = c.parent;
        if (parent != null && index.containsKey(parent)) {
          children.putIfAbsent(parent, () => []).add(c);
        } else {
          roots.add(c);
        }
      }
      if (!mounted) return;
      setState(() {
        _index = index;
        _children = children;
        _roots = roots;
        _chipsLoaded = true;
      });
    } on ApiException {
      _retryChips();
    } catch (_) {
      _retryChips();
    }
  }

  /// The board is a small read but arrives on the same cold start as the
  /// feed; a transient miss should not leave the rail empty for the session.
  void _retryChips() {
    if (!mounted) return;
    if (_chipAttempt >= 2) {
      setState(() => _chipsLoaded = true);
      return;
    }
    _chipAttempt++;
    Future<void>.delayed(Duration(seconds: 2 * _chipAttempt)).then((_) {
      if (mounted) _loadChips();
    });
  }

  void _selectDomain(int? id) {
    if (_activeDomainId == id) return;
    setState(() {
      _activeDomainId = id;
      _resetFeedState();
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _loadFeed(reset: true);
  }

  void _resetFeedState() {
    _threads.clear();
    _initialLoadDone = false;
    _error = null;
  }

  void _onScroll() {
    if (_loading || !_initialLoadDone) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      _loadFeed(reset: false);
    }
  }

  Future<void> _refresh() async {
    _chipAttempt = 0;
    unawaited(_loadChips());
    await _loadFeed(reset: true);
  }

  Future<void> _loadFeed({required bool reset}) async {
    if (!reset && (_loading || !_hasMore)) return;
    // Rapid community taps: the newest request wins, stale pages are dropped.
    final request = ++_requestId;
    final domainId = _activeDomainId;
    setState(() {
      _loading = true;
      if (reset) _error = null;
    });
    try {
      final page = await widget.domains.feed(
        domainIds: domainId == null ? const {} : {domainId},
        offset: reset ? 0 : _offset,
      );
      if (!mounted || request != _requestId) return;
      setState(() {
        if (reset) {
          _threads
            ..clear()
            ..addAll(page.threads);
          _offset = page.threads.length;
        } else {
          _threads.addAll(page.threads);
          _offset += page.threads.length;
        }
        _hasMore = page.hasMore;
        _total = page.total;
        _loading = false;
        _initialLoadDone = true;
      });
    } on ApiException catch (e) {
      if (!mounted || request != _requestId) return;
      setState(() {
        _loading = false;
        _initialLoadDone = true;
        if (_threads.isEmpty) _error = e.message;
      });
    } catch (_) {
      if (!mounted || request != _requestId) return;
      setState(() {
        _loading = false;
        _initialLoadDone = true;
        if (_threads.isEmpty) _error = 'Failed to load posts.';
      });
    }
  }

  void _open(DomainThread thread) {
    final builder = widget.threadBuilder;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => builder != null
          ? builder(thread)
          : DomainThreadScreen(
              domains: widget.domains,
              postId: thread.post.id,
              breadcrumbName: thread.domainName,
              social: widget.social,
            ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (!_chipsLoaded && !_initialLoadDone) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 14, bottom: 20),
        children: const [
          _CommunityRailSkeleton(),
          _FeedHeaderSkeleton(),
          DomainThreadRowSkeleton(),
          DomainThreadRowSkeleton(),
          DomainThreadRowSkeleton(),
        ],
      );
    }
    final showEmpty = _initialLoadDone && _threads.isEmpty && _error == null;
    final showError = _initialLoadDone && _threads.isEmpty && _error != null;
    final showSkeleton = _threads.isEmpty && !showEmpty && !showError;
    final root = _activeRoot;
    final siblings = _activeSiblings;
    return RefreshIndicator(
      onRefresh: _refresh,
      color: context.enclavd.link,
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _chipsLoaded
                  ? _CommunityRail(
                      roots: _roots,
                      total: _total,
                      activeDomainId: _activeDomainId,
                      activeRootId: root?.id,
                      onSelect: _selectDomain,
                    )
                  : const _CommunityRailSkeleton(),
            ),
          ),
          if (root != null && siblings.isNotEmpty)
            SliverToBoxAdapter(
              child: _SubdomainBar(
                root: root,
                children: siblings,
                activeDomainId: _activeDomainId,
                onSelect: _selectDomain,
              ),
            ),
          SliverToBoxAdapter(
            child: _FeedHeader(
              label: _feedLabel,
              total: _total,
            ),
          ),
          if (showError)
            SliverToBoxAdapter(child: _buildFeedError())
          else if (showEmpty)
            SliverToBoxAdapter(child: _buildEmpty())
          else if (showSkeleton)
            const SliverToBoxAdapter(
              child: Column(
                children: [
                  DomainThreadRowSkeleton(),
                  DomainThreadRowSkeleton(),
                  DomainThreadRowSkeleton(),
                ],
              ),
            )
          else
            SliverList.builder(
              itemCount: _threads.length + (_loading ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= _threads.length) return _buildLoadingRow();
                final thread = _threads[index];
                return DomainThreadRow(
                  key: ValueKey(thread.post.id),
                  thread: thread,
                  social: widget.social,
                  onTap: () => _open(thread),
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  String get _feedLabel {
    final active = _active;
    if (active == null) return 'LATEST POSTS';
    return 'IN ${active.name.toUpperCase()}';
  }

  Widget _buildEmpty() {
    final active = _active;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: _FeedNotice(
        icon: FontAwesomeIcons.solidCommentDots,
        title: 'No threads here yet',
        body: active == null
            ? 'The forum is quiet. Threads promoted to a domain will land here.'
            : 'Nothing has been filed under ${active.name} yet.',
      ),
    );
  }

  Widget _buildFeedError() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: _FeedNotice(
        icon: FontAwesomeIcons.cloudArrowDown,
        title: 'The forum could not be reached',
        body: _error!,
        action: TextButton(
          onPressed: () => _loadFeed(reset: true),
          style: TextButton.styleFrom(
            foregroundColor: context.enclavd.link,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle:
                const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          child: const Text('Try again'),
        ),
      ),
    );
  }

  Widget _buildLoadingRow() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 16),
      child: Center(child: ShimmerBox(width: 140, height: 18)),
    );
  }
}

class _CommunityRail extends StatefulWidget {
  const _CommunityRail({
    required this.roots,
    required this.total,
    required this.activeDomainId,
    required this.activeRootId,
    required this.onSelect,
  });

  final List<DomainCategory> roots;
  final int total;
  final int? activeDomainId;
  final int? activeRootId;
  final ValueChanged<int?> onSelect;

  @override
  State<_CommunityRail> createState() => _CommunityRailState();
}

class _CommunityRailState extends State<_CommunityRail> {
  final ScrollController _controller = ScrollController();
  bool _showEdgeFade = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncEdgeFade);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdgeFade());
  }

  void _syncEdgeFade() {
    if (!mounted || !_controller.hasClients) return;
    final show = _controller.position.extentAfter > 1;
    if (show != _showEdgeFade) {
      setState(() => _showEdgeFade = show);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncEdgeFade);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.roots.isEmpty) {
      return const SizedBox.shrink();
    }
    final surface = context.enclavd.background;
    return SizedBox(
      height: 108,
      child: Stack(
        children: [
          ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            itemCount: widget.roots.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 4),
            itemBuilder: (context, index) {
              if (index == 0) {
                return _CommunityTile(
                  label: 'All domains',
                  meta: widget.total == 0
                      ? 'Everything'
                      : '${widget.total} threads',
                  icon: FontAwesomeIcons.layerGroup,
                  accent: context.enclavd.link,
                  selected: widget.activeDomainId == null,
                  onTap: () => widget.onSelect(null),
                );
              }
              final domain = widget.roots[index - 1];
              return _CommunityTile(
                label: domain.name,
                meta: domain.postCount == 1
                    ? '1 thread'
                    : '${domain.postCount} threads',
                icon: domainIconFor(domain.icon, codePoint: domain.iconCode),
                accent: context.enclavd
                    .accentGlyph(domainColorFromHex(domain.color)),
                selected: widget.activeRootId == domain.id,
                onTap: () => widget.onSelect(domain.id),
              );
            },
          ),
          if (_showEdgeFade)
            Positioned(
              top: 0,
              right: 0,
              bottom: 0,
              width: 48,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [surface.withValues(alpha: 0), surface],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CommunityTile extends StatelessWidget {
  const _CommunityTile({
    required this.label,
    required this.meta,
    required this.icon,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String meta;
  final FaIconData icon;
  final Color accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 98,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
          child: Column(
            children: [
              AnimatedContainer(
                duration: AppMotion.fast,
                curve: AppMotion.emphasized,
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: selected
                      ? accent.withValues(alpha: 0.14)
                      : context.enclavd.card,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: selected
                        ? accent.withValues(alpha: 0.58)
                        : context.enclavd.border,
                    width: selected ? 1.5 : 1,
                  ),
                ),
                alignment: Alignment.center,
                child: FaIcon(
                  icon,
                  size: 21,
                  color: selected ? accent : accent.withValues(alpha: 0.78),
                ),
              ),
              const SizedBox(height: 7),
              SizedBox(
                width: 94,
                height: 15,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected
                          ? context.enclavd.textPrimary
                          : context.enclavd.textSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 1),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 9.5,
                  color: context.enclavd.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubdomainBar extends StatelessWidget {
  const _SubdomainBar({
    required this.root,
    required this.children,
    required this.activeDomainId,
    required this.onSelect,
  });

  final DomainCategory root;
  final List<DomainCategory> children;
  final int? activeDomainId;
  final ValueChanged<int?> onSelect;

  @override
  Widget build(BuildContext context) {
    final accent = context.enclavd.accentGlyph(domainColorFromHex(root.color));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 7, 0, 7),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: accent.withValues(alpha: 0.55),
              width: 2,
            ),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'SUBDOMAINS',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: context.enclavd.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Wrap(
                spacing: 16,
                runSpacing: 6,
                children: [
                  _SubdomainLink(
                    label: 'All',
                    selected: activeDomainId == root.id,
                    onTap: () => onSelect(root.id),
                  ),
                  for (final child in children)
                    _SubdomainLink(
                      label: child.name,
                      selected: activeDomainId == child.id,
                      onTap: () => onSelect(child.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubdomainLink extends StatelessWidget {
  const _SubdomainLink({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? context.enclavd.link : Colors.transparent,
                width: 1.5,
              ),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? context.enclavd.textPrimary
                  : context.enclavd.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _FeedHeader extends StatelessWidget {
  const _FeedHeader({required this.label, required this.total});

  final String label;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.3,
                color: context.enclavd.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '$total ${total == 1 ? 'thread' : 'threads'}',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: context.enclavd.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _FeedNotice extends StatelessWidget {
  const _FeedNotice({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final FaIconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
      decoration: BoxDecoration(
        color: context.enclavd.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.enclavd.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: context.enclavd.cardSecondary,
              borderRadius: BorderRadius.circular(9),
            ),
            alignment: Alignment.center,
            child: FaIcon(icon, size: 14, color: context.enclavd.textSecondary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: context.enclavd.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: context.enclavd.textSecondary,
                  ),
                ),
                if (action != null) ...[
                  const SizedBox(height: 4),
                  Align(alignment: Alignment.centerLeft, child: action!),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommunityRailSkeleton extends StatelessWidget {
  const _CommunityRailSkeleton();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 108,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        itemCount: 4,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, __) => const Column(
          children: [
            ShimmerBox(width: 52, height: 52, borderRadius: 15),
            SizedBox(height: 9),
            ShimmerBox(width: 58, height: 10),
            SizedBox(height: 4),
            ShimmerBox(width: 36, height: 8),
          ],
        ),
      ),
    );
  }
}

class _FeedHeaderSkeleton extends StatelessWidget {
  const _FeedHeaderSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 12),
      child: Row(
        children: [
          ShimmerBox(width: 110, height: 10),
          Spacer(),
          ShimmerBox(width: 54, height: 10),
        ],
      ),
    );
  }
}
