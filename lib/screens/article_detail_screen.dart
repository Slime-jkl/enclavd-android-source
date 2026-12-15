import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../api/api_client.dart';
import '../api/articles_service.dart';
import '../api/messages_service.dart'; // parseDbTime (DB UTC wall-clock)
import '../config/app_config.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/error_view.dart';
import '../utils/article_html.dart';
import '../utils/web_font.dart';
import '../widgets/article_card.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/enclavd_image.dart';
import '../widgets/personality_chip.dart';
import '../widgets/pinned_badge.dart';
import '../widgets/rank_badge.dart';
import '../widgets/shimmer.dart';
import '../widgets/ui/desktop_frame.dart';
import 'profile_screen.dart';
import '../services/analytics_service.dart';

class ArticleDetailScreen extends StatefulWidget {
  const ArticleDetailScreen({
    super.key,
    required this.articles,
    required this.slug,
    this.bodyBuilder,
  });

  final ArticlesService articles;
  final String slug;

  /// Test seam: replaces the WebView body under flutter test.
  final Widget Function(String html, String baseUrl)? bodyBuilder;

  @override
  State<ArticleDetailScreen> createState() => _ArticleDetailScreenState();
}

class _ArticleDetailScreenState extends State<ArticleDetailScreen> {
  Article? _article;
  String? _error;
  String _fontCss = '';

  // Like state: optimistic mirror of the server row.
  bool _liked = false;
  int _likeCount = 0;
  bool _likeBusy = false;

  @override
  void initState() {
    super.initState();
    trackScreen('/article');
    trackEvent('article_open', props: {'slug': widget.slug});
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _error = null);
    try {
      final article = await widget.articles.fetch(widget.slug);
      final fontCss = await montserratWebFontCss();
      if (!mounted) return;
      setState(() {
        _article = article;
        _fontCss = fontCss;
        _liked = article.liked;
        _likeCount = article.likeCount;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  Future<void> _toggleLike() async {
    final article = _article;
    if (article == null || _likeBusy) return;
    _likeBusy = true;
    // Optimistic flip (the site's setArticleHeart before the fetch).
    setState(() {
      _liked = !_liked;
      _likeCount += _liked ? 1 : -1;
    });
    try {
      final (liked, count) = await widget.articles.toggleLike(
        article.summary.id,
      );
      if (!mounted) return;
      trackEvent('article_liked', props: {
        'article_id': article.summary.id,
        'liked': liked,
      });
      // Reconcile with the server's truth.
      setState(() {
        _liked = liked;
        _likeCount = count;
      });
    } catch (_) {
      if (!mounted) return;
      // Rollback + toast on failure (the site's like_article failure path).
      setState(() {
        _liked = !_liked;
        _likeCount += _liked ? 1 : -1;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not like this article.')),
      );
    } finally {
      _likeBusy = false;
    }
  }

  void _openRelatedBySlug(String slug) {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ArticleDetailScreen(
          articles: widget.articles,
          slug: slug,
          bodyBuilder: widget.bodyBuilder,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _article?.summary.title;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          title ?? 'Article',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(child: _buildBody()),
    );
  }

  Widget _buildBody() {
    if (_error != null && _article == null) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    final article = _article;
    if (article == null) {
      return const _DetailSkeleton();
    }
    final html = buildArticleHtml(
      contentHtml: article.content,
      baseUrl: AppConfig.apiBaseUrl,
      fontCss: _fontCss,
    );
    // The whole page scrolls as one; the WebView is sized to its content.
    // Desktop caps the column the way the site's article page does.
    return DesktopFrame(
      maxWidth: 900,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          _ArticleHero(article: article),
          _AuthorRow(
            article: article,
            liked: _liked,
            likeCount: _likeCount,
            onLike: _toggleLike,
          ),
          if (article.tags.isNotEmpty) _TagChips(tags: article.tags),
          Divider(height: 1, color: context.enclavd.divider),
          _buildBodyView(html),
          if (article.related.isNotEmpty)
            _RelatedArticles(
              articles: article.related,
              onOpen: (a) => _openRelatedBySlug(a.slug),
            ),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  Widget _buildBodyView(String html) {
    final bodyBuilder = widget.bodyBuilder;
    if (bodyBuilder != null) {
      return bodyBuilder(html, AppConfig.apiBaseUrl);
    }
    Future<bool> onExternalLink(Uri uri) =>
        launchUrl(uri, mode: LaunchMode.externalApplication);
    // webview_flutter has no Windows implementation, so the desktop build
    // hosts the identical document in Edge WebView2 instead.
    if (defaultTargetPlatform == TargetPlatform.windows) {
      return _WindowsArticleBodyWebView(
        html: html,
        baseUrl: AppConfig.apiBaseUrl,
        onArticleLink: _openRelatedBySlug,
        onExternalLink: onExternalLink,
      );
    }
    return _ArticleBodyWebView(
      html: html,
      baseUrl: AppConfig.apiBaseUrl,
      onArticleLink: _openRelatedBySlug,
      onExternalLink: onExternalLink,
    );
  }
}

class _RelatedArticles extends StatelessWidget {
  const _RelatedArticles({required this.articles, required this.onOpen});

  final List<ArticleSummary> articles;
  final void Function(ArticleSummary article) onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 26, 16, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Continue Reading',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: context.enclavd.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        for (final a in articles)
          ArticleCard(article: a, onTap: () => onOpen(a)),
      ],
    );
  }
}

class _ArticleHero extends StatelessWidget {
  const _ArticleHero({required this.article});

  final Article article;

  @override
  Widget build(BuildContext context) {
    final a = article.summary;
    final cover = a.coverUrl(AppConfig.apiBaseUrl);
    if (cover == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (a.pinned) ...[const PinnedBadge(), const SizedBox(height: 10)],
            Text(
              a.title,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: context.enclavd.textPrimary,
                height: 1.25,
              ),
            ),
          ],
        ),
      );
    }
    return SizedBox(
      height: 250,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          EnclavdImage(
            cover,
            fit: BoxFit.cover,
            errorAsset: 'assets/images/no-image.jpg',
          ),
          // The cover fades into the page color so the title always sits on it.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 125, // the bottom HALF of the 250px hero
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, 0.5, 1],
                    colors: [
                      context.enclavd.background.withValues(alpha: 0),
                      context.enclavd.background.withValues(alpha: 0.5),
                      context.enclavd.background,
                    ],
                  ),
                ),
              ),
            ),
          ),
          // View chip (article.php: the primaryCardColor pill top-right).
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: context.enclavd.card,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FaIcon(
                    FontAwesomeIcons.eye,
                    size: 12,
                    color: context.enclavd.textPrimary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    formatViews(a.views),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: context.enclavd.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (a.pinned)
            const Positioned(top: 12, left: 12, child: PinnedBadge()),
          Positioned(
            left: 16,
            right: 16,
            bottom: 14,
            child: Text(
              a.title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                height: 1.25,
                shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthorRow extends StatelessWidget {
  const _AuthorRow({
    required this.article,
    required this.liked,
    required this.likeCount,
    required this.onLike,
  });

  final Article article;
  final bool liked;
  final int likeCount;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    final a = article.summary;
    final rankColor = context.enclavd.rankName(a.rank);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
      child: Row(
        children: [
          EnclavdAvatar(
            size: 42,
            url: a.avatarUrl(AppConfig.apiBaseUrl),
            rank: a.rank,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Rank badge above the username.
                RankBadge(rank: a.rank),
                const SizedBox(height: 5),
                // Tapping the identity block opens the author's profile.
                InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ProfileScreen(userId: a.authorId),
                    ),
                  ),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            a.authorUsername,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: rankColor,
                            ),
                          ),
                        ),
                        if (a.personalityType != null) ...[
                          const SizedBox(width: 6),
                          PersonalityChip(type: a.personalityType!),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                // Below the username: ONLY the published date.
                Text(
                  'Published on ${formatDateFull(a.publishedDate)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.enclavd.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          // The site's article heart: outline -> filled on like.
          InkWell(
            onTap: onLike,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FaIcon(
                    liked
                        ? FontAwesomeIcons.solidHeart
                        : FontAwesomeIcons.heart,
                    size: 22,
                    color: liked
                        ? context.enclavd.likeActive
                        : context.enclavd.textSecondary,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formatViews(likeCount),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: liked
                          ? context.enclavd.likeActive
                          : context.enclavd.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagChips extends StatelessWidget {
  const _TagChips({required this.tags});

  final List<String> tags;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tag in tags)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: context.enclavd.cardSecondary,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FaIcon(
                    FontAwesomeIcons.hashtag,
                    size: 10,
                    color: context.enclavd.link,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    tag,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.enclavd.textPrimary,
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

class _ArticleBodyWebView extends StatefulWidget {
  const _ArticleBodyWebView({
    required this.html,
    required this.baseUrl,
    required this.onArticleLink,
    required this.onExternalLink,
  });

  final String html;
  final String baseUrl;
  final void Function(String slug) onArticleLink;
  final void Function(Uri uri) onExternalLink;

  @override
  State<_ArticleBodyWebView> createState() => _ArticleBodyWebViewState();
}

class _ArticleBodyWebViewState extends State<_ArticleBodyWebView> {
  int _height = 0;

  /// True once the document has loaded its bundled fonts and can be shown
  /// without a fallback-font flash.
  bool _ready = false;

  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(context.enclavd.background)
    ..addJavaScriptChannel('EnclavdBridge', onMessageReceived: _onMeasure)
    ..setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (_) => _measure(),
        onNavigationRequest: _onNavigationRequest,
      ),
    )
    ..loadHtmlString(widget.html, baseUrl: widget.baseUrl);

  void _onMeasure(JavaScriptMessage message) {
    if (!mounted) return;
    final text = message.message.trim();
    // The document posts 'ready' once document.fonts.ready has resolved and
    // the body is revealed; until then a skeleton covers the WebView.
    if (text == 'ready') {
      if (!_ready) setState(() => _ready = true);
      return;
    }
    final h = int.tryParse(text);
    if (h == null || h <= 0 || h == _height) return;
    setState(() => _height = h);
  }

  void _measure() {
    _controller
        .runJavaScriptReturningResult('document.documentElement.scrollHeight')
        .then((value) {
      var raw = '$value'.trim();
      if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
        raw = raw.substring(1, raw.length - 1);
      }
      final h = int.tryParse(raw);
      if (h != null && h > 0) _onMeasure(JavaScriptMessage(message: '$h'));
    }).catchError((_) {});
  }

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final uri = Uri.parse(request.url);
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      final base = Uri.parse(widget.baseUrl);
      if (uri.host == base.host && uri.path.startsWith('/article/')) {
        final slug = uri.path.substring('/article/'.length).split('/').first;
        if (slug.isNotEmpty) widget.onArticleLink(slug);
      } else {
        widget.onExternalLink(uri);
      }
    }
    // Everything else (in-page anchors, data: URLs) stays put.
    return NavigationDecision.prevent;
  }

  @override
  Widget build(BuildContext context) {
    // Always mounted: a conditional mount deadlocks the measurement.
    final height = _height > 0 ? _height.toDouble() : 300.0;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        children: [
          Positioned.fill(child: WebViewWidget(controller: _controller)),
          // Hide the document (and the half-measured reflow) until its fonts
          // are in: the HTML keeps the body invisible until then, and this
          // shimmer occupies the same box so the transition is clean instead
          // of a flash of fallback glyphs.
          if (!_ready) const Positioned.fill(child: _ArticleBodySkeleton()),
        ],
      ),
    );
  }
}

/// Windows article body: the same HTML document as mobile, hosted in Edge
/// WebView2 through flutter_inappwebview. The document's
/// `EnclavdBridge.postMessage(value)` calls are mapped onto an
/// InAppWebView JS handler of the same name, so the measurement/reveal
/// protocol is unchanged.
class _WindowsArticleBodyWebView extends StatefulWidget {
  const _WindowsArticleBodyWebView({
    required this.html,
    required this.baseUrl,
    required this.onArticleLink,
    required this.onExternalLink,
  });

  final String html;
  final String baseUrl;
  final void Function(String slug) onArticleLink;
  final void Function(Uri uri) onExternalLink;

  @override
  State<_WindowsArticleBodyWebView> createState() =>
      _WindowsArticleBodyWebViewState();
}

/// Defines the channel name the document posts to, on top of the bridge
/// flutter_inappwebview installs (`window.flutter_inappwebview`).
const String _windowsBridgeShim = '''
window.EnclavdBridge = {
  postMessage: function (value) {
    try {
      window.flutter_inappwebview.callHandler('EnclavdBridge', String(value));
    } catch (e) {}
  }
};
''';

class _WindowsArticleBodyWebViewState
    extends State<_WindowsArticleBodyWebView> {
  int _height = 0;
  bool _ready = false;

  void _onMeasure(String raw) {
    if (!mounted) return;
    final text = raw.trim();
    if (text == 'ready') {
      if (!_ready) setState(() => _ready = true);
      return;
    }
    final h = int.tryParse(text);
    if (h == null || h <= 0 || h == _height) return;
    setState(() => _height = h);
  }

  Future<void> _measure(InAppWebViewController controller) async {
    try {
      final value = await controller.evaluateJavascript(
        source: 'document.documentElement.scrollHeight',
      );
      _onMeasure('$value');
    } catch (_) {
      // A failed measure just keeps the previous height.
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = _height > 0 ? _height.toDouble() : 300.0;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        children: [
          Positioned.fill(
            // Read-only body: keep WebView2 from grabbing focus on load,
            // which otherwise scrolls the page down to it.
            child: ExcludeFocus(
              child: InAppWebView(
                initialData: InAppWebViewInitialData(
                  data: widget.html,
                  baseUrl: WebUri(widget.baseUrl),
                ),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  transparentBackground: true,
                  supportZoom: false,
                  verticalScrollBarEnabled: false,
                  horizontalScrollBarEnabled: false,
                  disableContextMenu: true,
                ),
                initialUserScripts: UnmodifiableListView<UserScript>([
                  UserScript(
                    source: _windowsBridgeShim,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  ),
                ]),
                onWebViewCreated: (controller) {
                  controller.addJavaScriptHandler(
                    handlerName: 'EnclavdBridge',
                    callback: (args) {
                      if (args.isNotEmpty) _onMeasure('${args.first}');
                      return null;
                    },
                  );
                },
                onLoadStop: (controller, _) => _measure(controller),
                shouldOverrideUrlLoading: (controller, action) async {
                  final uri = action.request.url;
                  if (uri == null) return NavigationActionPolicy.ALLOW;
                  if (uri.scheme != 'http' && uri.scheme != 'https') {
                    return NavigationActionPolicy.ALLOW;
                  }
                  final base = Uri.parse(widget.baseUrl);
                  if (uri.host == base.host &&
                      uri.path.startsWith('/article/')) {
                    final slug =
                        uri.path.substring('/article/'.length).split('/').first;
                    if (slug.isNotEmpty) widget.onArticleLink(slug);
                  } else {
                    widget.onExternalLink(uri);
                  }
                  return NavigationActionPolicy.CANCEL;
                },
              ),
            ),
          ),
          if (!_ready) const Positioned.fill(child: _ArticleBodySkeleton()),
        ],
      ),
    );
  }
}

const List<double> _bodySkeletonLineWidths = [
  1.0,
  0.94,
  1.0,
  0.9,
  0.97,
  0.92,
  0.7,
];

/// Shimmering text lines shown in place of the article body until its
/// document has finished loading the bundled fonts.
class _ArticleBodySkeleton extends StatelessWidget {
  const _ArticleBodySkeleton();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.enclavd.background,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final available =
              constraints.maxHeight.isFinite ? constraints.maxHeight : 300.0;
          // Each line is 13 high + 11 gap, and the padding takes 32.
          final lines = ((available - 32) / 24).floor().clamp(1, 7);
          return SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < lines; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 11),
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: _bodySkeletonLineWidths[i],
                        child: const ShimmerBox(
                          width: double.infinity,
                          height: 13,
                          borderRadius: 4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      children: const [
        ShimmerBox(width: double.infinity, height: 250, borderRadius: 0),
        Padding(
          padding: EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerBox(width: double.infinity, height: 18),
              SizedBox(height: 8),
              ShimmerBox(width: 180, height: 18),
              SizedBox(height: 18),
              Row(
                children: [
                  ShimmerBox(width: 42, height: 42, shape: BoxShape.circle),
                  SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShimmerBox(width: 120, height: 14),
                      SizedBox(height: 6),
                      ShimmerBox(width: 90, height: 11),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The site's detail date: jS F Y h:i A on the DB wall-clock.
String formatDateFull(String dbUtc) {
  final t = parseDbTime(dbUtc);
  if (t == null) return '';
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final d = t.day;
  final suffix = switch (d % 100) {
    11 || 12 || 13 => 'th',
    _ => switch (d % 10) {
        1 => 'st',
        2 => 'nd',
        3 => 'rd',
        _ => 'th',
      },
  };
  final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final ampm = t.hour < 12 ? 'AM' : 'PM';
  final mm = t.minute.toString().padLeft(2, '0');
  return '$d$suffix ${months[t.month - 1]} ${t.year} $h12:$mm $ampm';
}

/// The site's number_format(): thousands with commas.
String formatViews(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}
