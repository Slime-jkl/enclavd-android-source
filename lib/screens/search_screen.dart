import 'dart:async';

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../api/search_service.dart';
import '../config/app_config.dart';
import '../services/analytics_service.dart';
import '../theme/enclavd_theme.dart';
import '../utils/content_spans.dart'; // plainEmojiSpans
import '../widgets/enclavd_avatar.dart';
import '../widgets/error_view.dart';
import '../widgets/personality_chip.dart';
import '../widgets/rank_badge.dart';
import '../widgets/shimmer.dart';
import 'post_detail_screen.dart';
import 'profile_screen.dart';

/// Full-screen search destination: a centered field with debounced live
/// results, grouped by members, posts and comments.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.search,
    this.active = true,
  });

  final SearchService search;

  /// True while the search destination owns the bottom-navigation selection.
  /// The field takes focus on arrival and gives it back when leaving.
  final bool active;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _debounce = Duration(milliseconds: 350);

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  Timer? _debounceTimer;

  List<SearchResult>? _results;
  String _query = '';
  String? _error;
  bool _loading = false;
  int _requestSeq = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    if (widget.active) _requestFocus();
  }

  @override
  void didUpdateWidget(SearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _requestFocus();
    } else if (!widget.active && oldWidget.active) {
      _focus.unfocus();
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _requestFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active) _focus.requestFocus();
    });
  }

  void _onTextChanged() {
    // The suffix clear button follows the text; the request itself waits for
    // a typing pause so a burst of keystrokes costs one round trip.
    setState(() {});
    final query = _controller.text.trim();
    _debounceTimer?.cancel();
    if (query.isEmpty) {
      _requestSeq++;
      setState(() {
        _query = '';
        _results = null;
        _error = null;
        _loading = false;
      });
      return;
    }
    _debounceTimer = Timer(_debounce, () => _runSearch(query));
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _debounceTimer?.cancel();
    final seq = ++_requestSeq;
    setState(() {
      _query = trimmed;
      _loading = true;
      _error = null;
      _results = null;
    });
    try {
      final results = await widget.search.search(trimmed);
      // Never send the query text itself; only whether it found anything.
      trackEvent('search_performed', props: {
        'result_count': results.length,
      });
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _error = 'Search failed. Check your connection and retry.';
        _loading = false;
      });
    }
  }

  void _clear() {
    _debounceTimer?.cancel();
    _controller.clear();
    _requestSeq++;
    setState(() {
      _query = '';
      _results = null;
      _error = null;
      _loading = false;
    });
    _focus.requestFocus();
  }

  void _open(SearchResult r) {
    _focus.unfocus();
    if (r.type == 'user') {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ProfileScreen(userId: r.userId),
      ));
      return;
    }
    // Posts and comments deep-link to the post (site parity).
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) =>
          PostDetailScreen(postId: r.type == 'comment' ? r.postId : r.id),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.enclavd.background,
      body: SafeArea(
        child: Column(
          children: [
            _buildSearchField(),
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    final hasText = _controller.text.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: TextField(
            key: const ValueKey('search-field'),
            controller: _controller,
            focusNode: _focus,
            textInputAction: TextInputAction.search,
            onSubmitted: _runSearch,
            style: TextStyle(
              fontSize: 15,
              color: context.enclavd.textPrimary,
            ),
            cursorColor: context.enclavd.link,
            decoration: InputDecoration(
              hintText: 'Search posts, people, comments...',
              hintStyle: TextStyle(
                color: context.enclavd.textSecondary.withValues(alpha: 0.8),
                fontSize: 15,
              ),
              isDense: true,
              filled: true,
              fillColor: context.enclavd.card,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              prefixIcon: SizedBox(
                width: 42,
                height: 42,
                child: Center(
                  child: FaIcon(
                    FontAwesomeIcons.magnifyingGlass,
                    key: const ValueKey('search-field-icon'),
                    size: 17,
                    color: hasText
                        ? context.enclavd.link
                        : context.enclavd.textSecondary,
                  ),
                ),
              ),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 42, minHeight: 42),
              suffixIcon: hasText
                  ? IconButton(
                      tooltip: 'Clear search',
                      onPressed: _clear,
                      icon: FaIcon(
                        FontAwesomeIcons.circleXmark,
                        size: 17,
                        color: context.enclavd.textSecondary,
                      ),
                    )
                  : null,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: context.enclavd.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: context.enclavd.link, width: 2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_query.isEmpty) return _buildIntro();
    if (_error != null) {
      return ErrorView(
        message: _error!,
        onRetry: () => _runSearch(_query),
      );
    }
    if (_loading || _results == null) return _buildSkeleton();
    final results = _results!;
    if (results.isEmpty) {
      return _buildEmpty();
    }
    return _buildResults(results);
  }

  Widget _buildIntro() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: context.enclavd.card,
                  shape: BoxShape.circle,
                  border: Border.all(color: context.enclavd.border),
                ),
                child: Center(
                  child: FaIcon(
                    FontAwesomeIcons.magnifyingGlass,
                    size: 24,
                    color: context.enclavd.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Search Enclavd',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: context.enclavd.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Find people, posts and comments across the site.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: context.enclavd.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FaIcon(
                FontAwesomeIcons.magnifyingGlass,
                size: 28,
                color: context.enclavd.textSecondary,
              ),
              const SizedBox(height: 12),
              Text(
                'No results for "$_query"',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: context.enclavd.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Try a different name, word or phrase.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: context.enclavd.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSkeleton() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: const [
            _SearchRowSkeleton(),
            _SearchRowSkeleton(),
            _SearchRowSkeleton(),
            _SearchRowSkeleton(),
            _SearchRowSkeleton(),
            _SearchRowSkeleton(),
          ],
        ),
      ),
    );
  }

  Widget _buildResults(List<SearchResult> results) {
    // Group by type, keeping the sections stable.
    final users = results.where((r) => r.type == 'user').toList();
    final posts = results.where((r) => r.type == 'post').toList();
    final comments = results.where((r) => r.type == 'comment').toList();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: RefreshIndicator(
          onRefresh: () => _runSearch(_query),
          color: context.enclavd.link,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              if (users.isNotEmpty) ...[
                const _SectionHeader('Members'),
                for (final r in users)
                  _ResultRow(result: r, onTap: () => _open(r)),
              ],
              if (posts.isNotEmpty) ...[
                const _SectionHeader('Posts'),
                for (final r in posts)
                  _ResultRow(result: r, onTap: () => _open(r)),
              ],
              if (comments.isNotEmpty) ...[
                const _SectionHeader('Comments'),
                for (final r in comments)
                  _ResultRow(result: r, onTap: () => _open(r)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.1,
          color: context.enclavd.textSecondary,
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.result, required this.onTap});

  final SearchResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final personality = context.enclavd.personalityColor(r.personalityType);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            EnclavdAvatar(
              size: 40,
              url: r.avatar.startsWith('/')
                  ? '${AppConfig.apiBaseUrl}${r.avatar}'
                  : r.avatar,
              rank: r.rank,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Username (rank color) + rank badge + personality chip.
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          r.username,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: r.rank == 'Blocked'
                                ? context.enclavd.rankName('Blocked')
                                : context.enclavd.rankName(r.rank),
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      RankBadge(rank: r.rank),
                      if (personality != null) ...[
                        const SizedBox(width: 6),
                        PersonalityChip(type: r.personalityType),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  _Subtitle(result: r),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Subtitle extends StatelessWidget {
  const _Subtitle({required this.result});

  final SearchResult result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final secondary = TextStyle(
        fontSize: 13, color: context.enclavd.textSecondary, height: 1.35);
    switch (r.type) {
      case 'user':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (r.content.isNotEmpty)
              Text(r.content,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: secondary),
            const SizedBox(height: 2),
            Text('${r.stats['posts'] ?? 0} posts', style: secondary),
          ],
        );
      case 'post':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
                TextSpan(children: plainEmojiSpans(r.content, emojiSize: 16)),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: secondary),
            const SizedBox(height: 3),
            Row(
              children: [
                FaIcon(FontAwesomeIcons.heart,
                    size: 11, color: context.enclavd.textSecondary),
                const SizedBox(width: 4),
                Text('${r.stats['likes'] ?? 0}',
                    style: TextStyle(
                        fontSize: 12, color: context.enclavd.textSecondary)),
                const SizedBox(width: 12),
                FaIcon(FontAwesomeIcons.comment,
                    size: 11, color: context.enclavd.textSecondary),
                const SizedBox(width: 4),
                Text('${r.stats['comments'] ?? 0}',
                    style: TextStyle(
                        fontSize: 12, color: context.enclavd.textSecondary)),
              ],
            ),
          ],
        );
      default: // comment
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
                TextSpan(children: plainEmojiSpans(r.content, emojiSize: 16)),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: secondary),
            if (r.postContent.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'On: '),
                    ...plainEmojiSpans(r.postContent, emojiSize: 15),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      color: context.enclavd.textSecondary,
                      fontStyle: FontStyle.italic)),
            ],
          ],
        );
    }
  }
}

class _SearchRowSkeleton extends StatelessWidget {
  const _SearchRowSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShimmerBox(width: 40, height: 40, shape: BoxShape.circle),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShimmerBox(width: 130, height: 14),
                SizedBox(height: 8),
                ShimmerBox(width: double.infinity, height: 12),
                SizedBox(height: 6),
                ShimmerBox(width: 90, height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
