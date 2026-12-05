import 'dart:async';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../api/articles_service.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/article_card.dart';
import '../widgets/error_view.dart';
import '../widgets/shimmer.dart';
import 'article_detail_screen.dart';

/// Width at which the news grid gains its second / third column.
const double _twoColumnWidth = 620;
const double _threeColumnWidth = 1000;

class ArticlesScreen extends StatefulWidget {
  const ArticlesScreen({
    super.key,
    required this.articles,
    this.detailBuilder,
  });

  final ArticlesService articles;

  /// Test seam: replaces the pushed detail screen under flutter test.
  final Widget Function(String slug)? detailBuilder;

  @override
  State<ArticlesScreen> createState() => _ArticlesScreenState();
}

class _ArticlesScreenState extends State<ArticlesScreen> {
  List<ArticleSummary> _pinned = const [];
  List<ArticleSummary> _articles = const [];
  bool _loading = true;
  bool _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final feed = await widget.articles.list();
      if (!mounted) return;
      setState(() {
        _pinned = feed.pinned;
        _articles = feed.articles;
        _loading = false;
        _loaded = true;
      });
      // The user has seen the newest articles; advance the badge baseline.
      unawaited(_storeSeenId(feed));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _storeSeenId(ArticlesFeed feed) async {
    var maxId = 0;
    for (final a in feed.pinned) {
      if (a.id > maxId) maxId = a.id;
    }
    for (final a in feed.articles) {
      if (a.id > maxId) maxId = a.id;
    }
    if (maxId <= 0) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(ArticlesService.seenIdPrefKey, maxId);
  }

  void _open(ArticleSummary a) {
    final builder = widget.detailBuilder;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => builder != null
          ? builder(a.slug)
          : ArticleDetailScreen(articles: widget.articles, slug: a.slug),
    ));
  }

  @override
  Widget build(BuildContext context) {
    // Hosted by the feed shell as its Updates tab body, so no Scaffold.
    return _buildBody();
  }

  Widget _buildBody() {
    if (!_loaded && _loading) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: const [
          _ArticleCardSkeleton(),
          _ArticleCardSkeleton(),
          _ArticleCardSkeleton(),
        ],
      );
    }
    if (_error != null && !_loaded) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    if (_pinned.isEmpty && _articles.isEmpty) {
      // Site empty state (articles.php "No Articles Yet").
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FaIcon(FontAwesomeIcons.newspaper,
                color: context.enclavd.textSecondary, size: 28),
            const SizedBox(height: 10),
            Text('No articles yet',
                style: TextStyle(color: context.enclavd.textSecondary)),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      color: context.enclavd.link,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Same shape as the feed: one column on phones, two once there is
          // room, three on a desktop window.
          final columns = constraints.maxWidth >= _threeColumnWidth
              ? 3
              : (constraints.maxWidth >= _twoColumnWidth ? 2 : 1);
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              if (_pinned.isNotEmpty) ...[
                const _SectionLabel('Pinned'),
                _ArticleGrid(
                  articles: _pinned,
                  columns: columns,
                  onOpen: _open,
                ),
              ],
              if (_articles.isNotEmpty) ...[
                const _SectionLabel('Latest'),
                _ArticleGrid(
                  articles: _articles,
                  columns: columns,
                  onOpen: _open,
                ),
              ],
              const SizedBox(height: 16),
            ],
          );
        },
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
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

/// Lays the cards out in `columns` equal tracks; one column keeps the plain
/// stacked list.
class _ArticleGrid extends StatelessWidget {
  const _ArticleGrid({
    required this.articles,
    required this.columns,
    required this.onOpen,
  });

  final List<ArticleSummary> articles;
  final int columns;
  final void Function(ArticleSummary) onOpen;

  @override
  Widget build(BuildContext context) {
    if (columns <= 1) {
      return Column(
        children: [
          for (final a in articles)
            ArticleCard(article: a, onTap: () => onOpen(a)),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final width =
            (constraints.maxWidth - 24 - gap * (columns - 1)) / columns;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: gap,
            children: [
              for (final a in articles)
                SizedBox(
                  width: width,
                  child: ArticleCard(
                    article: a,
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    onTap: () => onOpen(a),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ArticleCardSkeleton extends StatelessWidget {
  const _ArticleCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Material(
        color: context.enclavd.card,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ShimmerBox(width: double.infinity, height: 170, borderRadius: 0),
            Padding(
              padding: EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ShimmerBox(width: double.infinity, height: 15),
                  SizedBox(height: 6),
                  ShimmerBox(width: 150, height: 15),
                  SizedBox(height: 12),
                  Row(
                    children: [
                      ShimmerBox(width: 18, height: 18, shape: BoxShape.circle),
                      SizedBox(width: 8),
                      ShimmerBox(width: 130, height: 12),
                    ],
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
