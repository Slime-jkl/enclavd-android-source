import 'dart:async';
import 'dart:math' as math;

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../api/articles_service.dart';
import '../api/auth_service.dart';
import '../api/discover_service.dart';
import '../api/feed_service.dart';
import '../api/feedback_service.dart';
import '../api/site_config_service.dart';
import '../api/social_service.dart';
import '../config/app_config.dart';
import '../main.dart';
import '../services/analytics_service.dart';
import '../services/message_notifications.dart';
import '../services/realtime_service.dart';
import '../services/social_notifications.dart';
import '../services/sound_service.dart';
import '../theme/enclavd_theme.dart';
import '../utils/post_list.dart';
import '../widgets/brand_logo.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/error_view.dart';
import '../widgets/feed_impression_detector.dart';
import '../widgets/feed_sidebar.dart';
import '../widgets/feedback_carousel.dart';
import '../widgets/post_card.dart';
import '../widgets/shimmer.dart';
import '../widgets/suggestion_row.dart';
import '../widgets/ui/app_empty_state.dart';
import '../widgets/ui/app_motion.dart';
import '../widgets/ui/app_nav_bar.dart';
import '../widgets/ui/desktop_popover.dart';
import '../widgets/user_menu_drawer.dart';
import '../widgets/user_menu_panel.dart';
import 'compose_screen.dart';
import 'articles_screen.dart';
import 'ban_screen.dart';
import 'domains_screen.dart';
import 'feedback_screen.dart';
import 'hashtag_screen.dart';
import 'login_screen.dart';
import 'maintenance_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import 'test_screen.dart';
import 'votes_screen.dart';

/// The feed never gets wider than a social-feed column, however wide the
/// window is. Space beyond it goes to the side menus, never to the post card
/// and never to variable gutters.
const double _feedColumnMaxWidth = 560;

/// A rail never shrinks below this; that is what drives the breakpoints.
const double _railMinWidth = 220;

/// The whitespace between the feed and either rail. Fixed at every width.
const double _columnGap = 16;

const double _pagePadding = 12;

/// The exact fit for the capped feed plus one minimum-width rail.
const double _twoColumnWidth =
    _feedColumnMaxWidth + _railMinWidth + _columnGap + _pagePadding * 2;

/// The exact fit for the capped feed with a minimum-width rail on each side.
/// At this width both menus are already usable; no extra breathing room is
/// needed before showing the left rail.
const double _threeColumnWidth =
    _feedColumnMaxWidth + _railMinWidth * 2 + _columnGap * 2 + _pagePadding * 2;

/// Widths for the feed shell at a given window width.
///
/// The feed is capped; the rails absorb whatever is left at either end, so
/// the gap between a rail and the feed is always [gap]. There is no `Expanded`
/// space around the feed, which is what used to turn extra window width into
/// ever-growing gutters.
@visibleForTesting
class FeedColumnLayout {
  const FeedColumnLayout({
    required this.feedWidth,
    required this.railWidth,
    required this.hasLeftRail,
    required this.hasRightRail,
  });

  final double feedWidth;
  final double railWidth;
  final bool hasLeftRail;
  final bool hasRightRail;

  double get gap => _columnGap;
  double get pagePadding => _pagePadding;
}

@visibleForTesting
FeedColumnLayout feedColumnLayoutFor(double width) {
  final contentWidth = math.max(0.0, width - _pagePadding * 2);
  if (width >= _threeColumnWidth) {
    final feedWidth = math.max(
      0.0,
      math.min(
        _feedColumnMaxWidth,
        contentWidth - _columnGap * 2 - _railMinWidth * 2,
      ),
    );
    final railWidth = math.max(
      _railMinWidth,
      (contentWidth - feedWidth - _columnGap * 2) / 2,
    );
    return FeedColumnLayout(
      feedWidth: feedWidth,
      railWidth: railWidth,
      hasLeftRail: true,
      hasRightRail: true,
    );
  }
  if (width >= _twoColumnWidth) {
    final feedWidth = math.max(
      0.0,
      math.min(
        _feedColumnMaxWidth,
        contentWidth - _columnGap - _railMinWidth,
      ),
    );
    final railWidth = math.max(
      _railMinWidth,
      contentWidth - feedWidth - _columnGap,
    );
    return FeedColumnLayout(
      feedWidth: feedWidth,
      railWidth: railWidth,
      hasLeftRail: false,
      hasRightRail: true,
    );
  }
  return FeedColumnLayout(
    feedWidth: math.min(_feedColumnMaxWidth, width),
    railWidth: 0,
    hasLeftRail: false,
    hasRightRail: false,
  );
}

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});

  static const routeName = '/feed';

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  AppServices? _services;
  CurrentUser? _me;
  bool _banGateHandled = false;

  // Maintenance mode: banner for allowed ranks, lockout screen otherwise.
  MaintenanceConfig? _maintenance;
  bool _maintenanceGateHandled = false;

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  // Anchors for the desktop popovers that hang off the header buttons.
  final GlobalKey _menuAnchorKey = GlobalKey();
  final GlobalKey _bellAnchorKey = GlobalKey();

  bool get _isDesktop => MediaQuery.sizeOf(context).width >= _desktopBreakpoint;
  final _scrollController = ScrollController();
  final List<Post> _posts = [];
  FeedPage? _lastPage;
  FeedSurface _surface = FeedSurface.forYou;
  bool _loading = false;
  bool _initialLoadDone = false;
  String? _error;

  // Batched impression logging (1 POST per ~2s, not per card).
  final List<FeedImpression> _pendingImpressions = [];
  Timer? _impressionTimer;

  // Follow suggestions row (horizontal cards above the feed).
  List<SuggestedUser> _suggestions = [];
  int? _suggestionsBusyId;

  // Desktop rail widgets (popular hashtags, top prestige, newest members).
  DiscoverData? _discover;

  // Targeted feedback banners + the personality-test alert carousel.
  FeedbackBannerList? _feedback;

  // New-posts pill

  int _seenMaxId = 0;
  bool _showNewPostsPill = false;
  int _newPostCount = 0;

  // Unread messages badge
  int _unreadMessages = 0;
  Timer? _unreadTimer;

  // Unread notifications badge
  int _notifUnread = 0;
  StreamSubscription<RealtimeEvent>? _realtimeSub;
  StreamSubscription<bool>? _sseStatusSub;

  // New-articles dot on the header news button
  bool _hasNewArticles = false;

  // Nav pages switch in place under one header + bottom nav; bodies build
  // lazily on first tab visit.
  int _navIndex = 0;
  bool _domainsTabBuilt = false;
  bool _votesTabBuilt = false;
  bool _searchTabBuilt = false;
  bool _profileTabBuilt = false;
  bool _drawerOpen = false;

  // Short fade/slide the IndexedStack plays when the destination changes.
  // State is retained; only the surface motion is animated.
  late final AnimationController _tabTransition;
  double _tabDirection = 1;

  // Server-driven bottom nav; defaults until the fetch lands.
  List<NavLink> _nav = const [];

  static const _defaultNav = [
    NavLink(url: '', text: 'Feed', public: true),
    NavLink(url: 'domain', text: 'Domains', public: false),
  ];

  static const _knownNavUrls = {'', 'domain', 'vote'};

  List<NavLink> get _effectiveNav => _nav.isNotEmpty ? _nav : _defaultNav;

  /// News moved out of the bottom bar into the header. Keep it hidden when
  /// the site's own nav no longer exposes the page, but show it while the
  /// nav request is still in flight (empty [_nav] = shipped defaults).
  bool get _showNewsAction {
    if (_services == null) return false;
    return _nav.isEmpty || _nav.any((link) => link.url == 'articles');
  }

  List<NavLink> get _tabs {
    final loggedIn = _services?.apiClient.hasSession ?? true;
    final seen = <String>{};
    final pages = [
      for (final link in _effectiveNav)
        if (_knownNavUrls.contains(link.url) &&
            seen.add(link.url) &&
            (link.public || loggedIn))
          link,
    ];
    // Search is a first-class destination, not a header action: it sits in
    // the middle of the destinations so it is the centre of the nav.
    pages.insert(
      pages.length ~/ 2,
      const NavLink(url: 'search', text: 'Search', public: true),
    );
    return pages;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabTransition = AnimationController(
      vsync: this,
      duration: AppMotion.fast,
      value: 1,
    );
    _scrollController.addListener(_onScroll);
    _init();
  }

  Future<void> _init() async {
    _services = await AppServices.create();
    if (!mounted) return;
    _loadMe();
    _loadFirst();
    _loadSuggestions();
    _loadDiscover();
    _loadFeedback();
    _loadUnread();
    _loadNotifUnread();
    _loadNav();
    _checkNewArticles();
    // SSE updates badges instantly; the 30s poll covers a dead stream.
    _unreadTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_services?.realtime.isSseConnected ?? false) {
        // DIAGNOSTIC: poll must not run while the stream is live (zombie tell).
        debugPrint('FS: poll skipped (sse connected)');
        return;
      }
      _loadUnread();
      _loadNotifUnread();
    });
    final realtime = _services!.realtime;
    // Fresh stream: anything missed while the old one was down gets
    // reconciled from REST.
    _sseStatusSub = realtime.sseStatus.listen((connected) {
      if (!connected) return;
      debugPrint('FS: sse reconnected - reconciling badges');
      _loadUnread();
      _loadNotifUnread();
    });
    _realtimeSub = realtime.events.listen((event) {
      debugPrint('FS: event ${event.type} unread=${event.unreadCount}');
      if (event.type == 'message_unread') {
        // Badge ping = a new message: surface it as a device notification.
        MessageNotifications.instance?.handleUnreadPing();
        if (event.unreadCount != null &&
            mounted &&
            event.unreadCount != _unreadMessages) {
          setState(() => _unreadMessages = event.unreadCount!);
        }
      } else if (event.type == 'notification') {
        // Badge ping = a like/comment/mention: surface it as a device
        // notification (the drawer's own listener refreshes the drawer).
        SocialNotifications.instance?.handleNotificationPing();
        if (event.unreadCount != null &&
            mounted &&
            event.unreadCount != _notifUnread) {
          setState(() => _notifUnread = event.unreadCount!);
        }
      }
    });
    realtime.connectSse();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unreadTimer?.cancel();
    _realtimeSub?.cancel();
    _sseStatusSub?.cancel();
    _tabTransition.dispose();
    _flushImpressions();
    _impressionTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  /// Android drops idle SSE sockets, so resume reconnects and re-syncs badges.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Foreground: probe the WS, force a fresh SSE stream, re-sync badges.
    debugPrint('FS: resumed - reconnecting realtime, re-syncing badges');
    _services?.realtime.onForeground();
    _loadUnread();
    _loadNotifUnread();
    _checkNewArticles();
    _loadFeedback();
    // Mid-session ban gate (web parity).
    _loadMe();
  }

  Future<void> _loadMe() async {
    try {
      final me = await _services!.auth.me();
      if (!mounted) return;
      if (me != null && me.banned) {
        if (_banGateHandled) return;
        _banGateHandled = true;
        Navigator.of(context)
            .pushNamedAndRemoveUntil(BanScreen.routeName, (_) => false);
        return;
      }
      // Mid-session maintenance gate (web parity).
      if (me != null) {
        try {
          final cfg = await _services!.siteConfig.fetch();
          if (!mounted) return;
          if (cfg.maintenance.enabled) {
            if (!cfg.maintenance.allowedRanks.contains(me.rank)) {
              if (_maintenanceGateHandled) return;
              _maintenanceGateHandled = true;
              Navigator.of(context).pushNamedAndRemoveUntil(
                MaintenanceScreen.routeName,
                (_) => false,
              );
              return;
            }
            setState(() => _maintenance = cfg.maintenance);
          } else {
            setState(() => _maintenance = null);
          }
        } catch (_) {
          // Non-fatal: keep whatever banner state we had.
        }
      }
      setState(() => _me = me);
    } catch (_) {
      // Non-fatal: the header falls back to a placeholder avatar.
    }
  }

  Future<void> _loadNav() async {
    final services = _services;
    if (services == null) return;
    try {
      final cfg = await services.siteConfig.fetch();
      if (!mounted) return;
      setState(() => _nav = cfg.nav);
    } catch (_) {
      // Non-fatal: keep the default tabs.
    }
  }

  bool get _showTestBanner {
    final me = _me;
    return me != null &&
        (me.personalityType == null || me.personalityType!.isEmpty);
  }

  Future<void> _openPersonalityTest() async {
    final services = _services;
    if (services == null) return;
    final completed = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const TestScreen()));
    if (completed == true && mounted) {
      _loadMe();
      _loadFeedback();
    }
  }

  Future<void> _loadFeedback() async {
    final services = _services;
    if (services == null) return;
    try {
      final list = await services.feedback.fetchBanners();
      if (!mounted) return;
      setState(() => _feedback = list);
    } catch (_) {
      // Non-fatal: the personality alert still has its local fallback.
    }
  }

  Future<void> _openFeedback(FeedbackBanner form) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => FeedbackScreen(formId: form.id)),
    );
    if (mounted) _loadFeedback();
  }

  Future<void> _dismissFeedback(FeedbackBanner form) async {
    final services = _services;
    if (services == null) return;
    try {
      await services.feedback.dismiss(form.id);
      if (!mounted) return;
      final current = _feedback;
      if (current == null) return;
      setState(() {
        _feedback = FeedbackBannerList(
          personalityTestRequired: current.personalityTestRequired,
          forms: [
            for (final item in current.forms)
              if (item.id != form.id) item,
          ],
        );
      });
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } catch (_) {
      if (mounted) _toast('Could not dismiss this survey.');
    }
  }

  void _openProfile(int userId) {
    if (userId <= 0) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ProfileScreen(userId: userId)),
    );
  }

  void _openHashtag(String tag) {
    if (tag.isEmpty) return;
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => HashtagScreen(tag: tag)));
  }

  Future<void> _loadUnread() async {
    final services = _services;
    if (services == null) return;
    try {
      final count = await services.messages.unreadCount();
      if (mounted && count != _unreadMessages) {
        setState(() => _unreadMessages = count);
      }
      // Every poll also evaluates the notification path (SSE is the
      // instant trigger; the poll is the guaranteed fallback).
      MessageNotifications.instance?.handleUnreadPing();
    } catch (_) {
      // Non-fatal: the badge keeps its last known value.
    }
  }

  Future<void> _loadNotifUnread() async {
    final services = _services;
    if (services == null) return;
    try {
      final count = await services.notifications.unreadCount();
      if (mounted && count != _notifUnread) {
        setState(() => _notifUnread = count);
      }
      SocialNotifications.instance?.handleNotificationPing();
    } catch (_) {
      // Non-fatal: the badge keeps its last known value.
    }
  }

  /// The member menu: a sliding drawer on phones (as shipped), a floating
  /// panel under the menu button on desktop.
  Future<void> _openUserMenu() async {
    if (_isDesktop) {
      await showUserMenuPopover(
        context: context,
        anchorKey: _menuAnchorKey,
        onSignOut: _logout,
      );
      return;
    }
    _scaffoldKey.currentState?.openDrawer();
  }

  Future<void> _openMessages() async {
    final services = _services;
    if (services == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MessagesScreen(
          messages: services.messages,
          auth: services.auth,
          myUserId: _me?.id,
          realtime: services.realtime,
        ),
      ),
    );
    if (mounted) _loadUnread();
  }

  Future<void> _checkNewArticles() async {
    final services = _services;
    if (services == null) return;
    try {
      final latest = await services.articles.latestId();
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getInt(ArticlesService.seenIdPrefKey);
      if (stored == null) {
        await prefs.setInt(ArticlesService.seenIdPrefKey, latest);
        return; // first run: baseline, no dot
      }
      if (!mounted || latest <= stored) return;
      if (!_hasNewArticles) {
        setState(() => _hasNewArticles = true);
      }
    } catch (_) {
      // Non-fatal: the dot just does not appear on this check.
    }
  }

  Future<void> _openNews() async {
    final services = _services;
    if (services == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('News')),
          body: ArticlesScreen(articles: services.articles),
        ),
      ),
    );
    // The screen advanced the seen-id baseline while it was open.
    if (mounted && _hasNewArticles) {
      setState(() => _hasNewArticles = false);
    }
  }

  Future<void> _openNotifications() async {
    final services = _services;
    if (services == null) return;
    if (_isDesktop) {
      // Desktop: the bell drops its list down as a panel instead of
      // replacing the whole window with a screen.
      await showDesktopPopover(
        context: context,
        anchorKey: _bellAnchorKey,
        width: 400,
        maxHeight: 560,
        child: NotificationsScreen(
          notifications: services.notifications,
          realtime: services.realtime,
          embedded: true,
        ),
      );
      if (mounted) _loadNotifUnread();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NotificationsScreen(
          notifications: services.notifications,
          realtime: services.realtime,
        ),
      ),
    );
    if (mounted) _loadNotifUnread();
  }

  Future<void> _loadFirst() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _services!.feed.firstPage(
        limit: AppConfig.feedPageSize,
        surface: _surface,
      );
      if (!mounted) return;
      setState(() {
        _posts
          ..clear()
          ..addAll(page.posts);
        _lastPage = page;
        _loading = false;
        _initialLoadDone = true;
        // A fresh first page re-baselines what counts as seen.
        _seenMaxId = feedMaxPostId(page.posts, _seenMaxId);
        _showNewPostsPill = false;
        _newPostCount = 0;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _initialLoadDone = true;
        _error = e.status == 401
            ? 'Session expired. Please log in again.'
            : e.message;
      });
      if (e.status == 401) {
        await _services!.apiClient.clearSession();
        if (mounted) {
          Navigator.of(context)
              .pushNamedAndRemoveUntil(LoginScreen.routeName, (_) => false);
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _initialLoadDone = true;
        _error = 'Failed to load the feed.';
      });
    }
  }

  /// Follow suggestions for the header row. Fires on first load and on
  /// every pull-to-refresh; a failed fetch just hides the row.
  Future<void> _loadSuggestions() async {
    final services = _services;
    if (services == null) return;
    try {
      final list = await services.social.followSuggestions();
      if (!mounted) return;
      setState(() => _suggestions = list);
    } catch (_) {
      if (!mounted) return;
      setState(() => _suggestions = const []);
    }
  }

  /// Desktop-rail widgets (popular hashtags, top prestige, newest
  /// members). Fetched once per feed load; a server without the endpoint
  /// simply yields no rail, so failures stay silent.
  Future<void> _loadDiscover() async {
    final services = _services;
    if (services == null) return;
    try {
      final data = await DiscoverService(services.apiClient).fetch();
      if (!mounted) return;
      setState(() => _discover = data);
    } catch (_) {
      // No rail; the feed itself is unaffected.
    }
  }

  /// Follow/unfollow from a suggestion card. Success removes the card
  /// (Instagram behavior: the suggestion is spent once followed).
  Future<void> _followSuggestion(SuggestedUser user) async {
    if (_suggestionsBusyId != null) return;
    setState(() => _suggestionsBusyId = user.id);
    try {
      await _services!.profile.toggleFollow(user.id);
      if (!mounted) return;
      setState(() {
        _suggestions.removeWhere((s) => s.id == user.id);
        _suggestionsBusyId = null;
      });
      _toast('Following @${user.username}');
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _suggestionsBusyId = null);
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _suggestionsBusyId = null);
      _toast('Could not update the follow.');
    }
  }

  void _onScroll() {
    if (_loading || !_initialLoadDone) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      _loadNext();
    }
  }

  Future<void> _loadNext() async {
    if (_loading || _lastPage == null || !_lastPage!.hasMore) return;
    setState(() => _loading = true);
    try {
      final page = await _services!.feed.nextPage(
        _lastPage!,
        limit: AppConfig.feedPageSize,
        surface: _surface,
      );
      if (!mounted) return;
      setState(() {
        _posts.addAll(feedAppendPosts(_posts, page.posts));
        _lastPage = page;
        _loading = false;
        // Loaded posts are seen: raise the threshold so a refresh that
        // drops them from the first page never re-offers them via the
        // pill (the old code only tracked first-page maxima, so a post
        // read deep on page 3 came back as "new" on the next pull).
        _seenMaxId = feedMaxPostId(page.posts, _seenMaxId);
      });
    } on ApiException {
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _refresh({bool playSound = true}) async {
    final services = _services;
    if (services == null) {
      await _loadFirst();
      if (playSound) SoundService.instance.action();
      return;
    }
    // One list mutation at a time: a pull during a load-more or a pill
    // merge would race the replace below (the pull simply re-runs later).
    if (_loading) return;
    _loading = true;
    // Delta check for the pill only: newer posts are offered, never
    // auto-inserted.
    FeedPage? delta;
    try {
      delta = await services.feed.newerThan(
        _seenMaxId,
        limit: AppConfig.feedPageSize,
        surface: _surface,
      );
    } catch (_) {
      delta = null; // best-effort; the full reload below still runs
    }
    // The ranked first page replaces the list, exactly like a website reload.
    try {
      final page = await services.feed.firstPage(
        limit: AppConfig.feedPageSize,
        surface: _surface,
      );
      if (!mounted) return;
      final pillPosts = delta == null
          ? const <Post>[]
          : pillEligiblePosts(delta.posts, page.posts, _seenMaxId);
      setState(() {
        _posts
          ..clear()
          ..addAll(page.posts);
        _lastPage = page;
        _loading = false;
        _error = null;
        _initialLoadDone = true;
        _seenMaxId = feedMaxPostId(page.posts, _seenMaxId);
        _showNewPostsPill = pillPosts.isNotEmpty;
        _newPostCount = pillPosts.length;
      });
      // Fresh suggestions alongside the fresh feed (server cache may have
      // been invalidated by follows elsewhere).
      unawaited(_loadSuggestions());
      unawaited(_loadDiscover());
      unawaited(_loadFeedback());
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _initialLoadDone = true;
        if (_posts.isEmpty) _error = e.message;
      });
      if (e.status == 401) {
        await services.apiClient.clearSession();
        if (mounted) {
          Navigator.of(context)
              .pushNamedAndRemoveUntil(LoginScreen.routeName, (_) => false);
        }
      } else if (_posts.isNotEmpty) {
        // The old list stays (a failed refresh never blanks the feed),
        // but a silent no-op reads as "refresh did nothing" - say so.
        _toast("Couldn't refresh. Check your connection.");
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _initialLoadDone = true;
        if (_posts.isEmpty) _error = 'Failed to load the feed.';
      });
      if (_posts.isNotEmpty) {
        _toast("Couldn't refresh. Check your connection.");
      }
    }
    // Site's action_sound on an explicit refresh; Home is silent.
    if (playSound) SoundService.instance.action();
  }

  Future<void> _loadNewPosts() async {
    final services = _services;
    if (services == null || _loading) return;
    // Latest has no score cursor to merge into; a plain refresh puts the
    // new posts at the top in chronological order.
    if (_surface == FeedSurface.latest) {
      await _refresh(playSound: false);
      return;
    }
    FeedPage? delta;
    try {
      delta = await services.feed.newerThan(
        _seenMaxId,
        limit: AppConfig.feedPageSize,
        surface: _surface,
      );
    } catch (_) {
      delta = null;
    }
    if (!mounted) return;
    if (delta == null) return; // keep the pill; the next refresh retries
    final onList = {for (final p in _posts) p.id};
    final fresh = [
      for (final p in delta.posts)
        if (p.id > _seenMaxId && !onList.contains(p.id)) p,
    ];
    if (fresh.isEmpty) {
      setState(() {
        _showNewPostsPill = false;
        _newPostCount = 0;
      });
      return;
    }
    // The new posts land at their TRUE ranked slots, never on a fake top
    // above the ranking: fetch keyset pages until the loaded window
    // covers the lowest new post, then merge. The list stays a
    // contiguous (feed_score, id) DESC prefix, so a later refresh shows
    // exactly the same order and nothing visibly re-shuffles.
    _loading = true;
    final pending = [...fresh]..sort(feedRankCompare);
    try {
      final pages = <FeedPage>[];
      var cursor = _lastPage;
      // Bounded: a post ranked absurdly deep is not worth 6+ back-to-back
      // fetches (capped at 5 pages per tap).
      var guard = 0;
      var loaded = _posts;
      while (guard++ < 5) {
        final tail = loaded.isEmpty ? null : loaded.last;
        // The lowest pending post fits inside the loaded window already.
        if (tail != null && feedRankCompare(pending.last, tail) <= 0) break;
        if (cursor == null || !cursor.hasMore) break; // feed fully loaded
        cursor = await services.feed.nextPage(
          cursor,
          limit: AppConfig.feedPageSize,
          surface: _surface,
        );
        if (!mounted) return;
        pages.add(cursor);
        loaded = feedMergeRanked(loaded, cursor.posts);
      }
      if (!mounted) return;
      if (loaded.isNotEmpty && feedRankCompare(pending.last, loaded.last) > 0) {
        // Cap hit with posts still below the window: keep the window we
        // gained (contiguous ranked rows are never wasted) and leave the
        // pill up - a later tap or scroll reaches the rest.
        setState(() {
          _posts
            ..clear()
            ..addAll(loaded);
          if (pages.isNotEmpty) _lastPage = pages.last;
          _loading = false;
          _seenMaxId = feedMaxPostId(loaded, _seenMaxId);
        });
        return;
      }
      final merged = feedMergeRanked(loaded, pending);
      final newIds = {for (final p in fresh) p.id};
      var topNew = -1;
      for (var i = 0; i < merged.length; i++) {
        if (newIds.contains(merged[i].id)) {
          topNew = i;
          break;
        }
      }
      setState(() {
        _posts
          ..clear()
          ..addAll(merged);
        if (pages.isNotEmpty) _lastPage = pages.last;
        _loading = false;
        _showNewPostsPill = false;
        _newPostCount = 0;
        // Everything displayed counts as seen (the web marks a card seen
        // the moment it is in the DOM).
        _seenMaxId = feedMaxPostId(merged, _seenMaxId);
      });
      // New content landed in the top region: take the user there. When
      // it sits below the fold their position is kept instead.
      if (topNew >= 0 &&
          topNew < 10 &&
          _scrollController.hasClients &&
          _scrollController.offset > 200) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    } catch (_) {
      // A mid-extend fetch failed: nothing was merged, the pill stays,
      // and the next refresh offers the posts again.
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _jumpToTopAndRefresh() {
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
    unawaited(_refresh(playSound: false));
  }

  Future<void> _openComposer() async {
    final created = await ComposeScreen.open(context);
    if (created == true && mounted) {
      // The new post is score-ranked, so a first-page refetch surfaces it.
      _loadFirst();
    }
  }

  Future<void> _editPost(Post post) async {
    final saved = await ComposeScreen.open(context, post: post);
    if (saved == true && mounted) _loadFirst();
  }

  Future<void> _deletePost(Post post) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this post?'),
        content: const Text(
          'This cannot be undone. The post and its image '
          '(if any) will be permanently removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              'Delete',
              style: TextStyle(color: context.enclavd.likeActive),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await _services!.posts.deletePost(postId: post.id, content: post.content);
      if (!mounted) return;
      setState(() => _posts.removeWhere((p) => p.id == post.id));
      _toast('Post deleted');
    } on ApiException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast('Could not delete the post.');
    }
  }

  /// A card changed its own like/comment/ignite state: the list keeps the
  /// record, so the next rebuild of that card (a scroll out and back) restores
  /// it instead of the snapshot the feed loaded.
  void _postUpdated(Post post) {
    setState(() => replacePost(_posts, post));
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _logout() async {
    // The realtime token dies with the session; close the streams first.
    _services?.realtime.dispose();
    final services = await AppServices.create();
    await services.auth.logout();
    if (!mounted) return;
    Navigator.of(context)
        .pushNamedAndRemoveUntil(LoginScreen.routeName, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    // Derived from the server nav rules or the shipped defaults.
    final tabs = _tabs;
    final isFeed = _navIndex < tabs.length && tabs[_navIndex].url == '';
    final profileRankColor = me == null
        ? context.enclavd.textSecondary
        : context.enclavd.rankName(me.banned ? 'Blocked' : me.rank);
    // One shell breakpoint: above it the side rail replaces the bottom bar
    // and the header actions group up.
    final desktop = MediaQuery.sizeOf(context).width >= _desktopBreakpoint;
    final navAvatar = me != null
        ? EnclavdAvatar(
            size: 30,
            url: me.avatarUrl(AppConfig.apiBaseUrl),
            rank: me.banned ? 'Blocked' : me.rank,
          )
        : Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.enclavd.cardSecondary,
            ),
            child: Center(
              child: FaIcon(
                FontAwesomeIcons.solidUser,
                size: 14,
                color: context.enclavd.textSecondary,
              ),
            ),
          );
    return PopScope(
      // Back from a secondary destination returns to Home instead of
      // dropping the whole app; back on Home still leaves.
      canPop: _navIndex == 0 && !_drawerOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // Back closes the user menu before it changes destination.
        if (_drawerOpen) {
          _scaffoldKey.currentState?.closeDrawer();
          return;
        }
        final home = tabs.indexWhere((tab) => tab.url == '');
        if (home >= 0) _selectDestination(tabs, home);
      },
      child: Scaffold(
        key: _scaffoldKey,
        onDrawerChanged: (open) {
          if (!mounted || _drawerOpen == open) return;
          setState(() => _drawerOpen = open);
        },
        // Desktop gets the custom header so the destinations can sit dead
        // centre on the window; phones keep the plain AppBar.
        appBar: desktop
            ? _buildDesktopHeader(tabs, me != null ? navAvatar : null)
            : AppBar(
                // Site header: menu leading, then the logo; notification icons on
                // the right.
                leading: KeyedSubtree(
                  key: _menuAnchorKey,
                  child: IconButton(
                    key: const ValueKey('header-menu'),
                    icon: FaIcon(
                      FontAwesomeIcons.bars,
                      size: 20,
                      color: context.enclavd.textSecondary,
                    ),
                    tooltip: 'Menu',
                    onPressed: _openUserMenu,
                  ),
                ),
                titleSpacing: 8,
                // Desktop puts the destinations in the header, website-style:
                // logo, then the nav, then the action cluster on the right.
                title: desktop
                    ? Row(
                        children: [
                          const BrandLogo(height: 20),
                          const SizedBox(width: 14),
                          Flexible(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (var i = 0; i < tabs.length; i++)
                                    _HeaderNavLink(
                                      icon: _tabIconData(tabs[i]),
                                      label: tabs[i].text,
                                      selected: _navIndex == i,
                                      onTap: () => _selectDestination(tabs, i),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      )
                    : const BrandLogo(height: 22),
                actions: [
                  if (desktop && me != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Semantics(
                        button: true,
                        label: 'Your profile',
                        child: InkWell(
                          onTap: () => _selectProfileTab(tabs),
                          borderRadius: BorderRadius.circular(999),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: navAvatar,
                          ),
                        ),
                      ),
                    ),
                  ..._headerActions(context, desktop),
                ],
              ),
        // The user menu lives in the header now, opened by the leading menu
        // button on every destination.
        drawer: _services == null ? null : UserMenuDrawer(onSignOut: _logout),
        // Tabs switch in place, keeping scroll positions; header, drawer and
        // bottom nav stay common.
        body: Column(
          children: [
            // Maintenance banner for allowed ranks.
            if (_maintenance != null) _MaintenanceBanner(config: _maintenance!),
            Expanded(
              child: AnimatedBuilder(
                animation: _tabTransition,
                child: IndexedStack(
                  index: _navIndex,
                  children: [
                    for (final tab in tabs)
                      switch (tab.url) {
                        '' => RefreshIndicator(
                            onRefresh: () => _refresh(),
                            color: context.enclavd.link,
                            child: _buildBody(),
                          ),
                        'domain' => _domainsTabBuilt && _services != null
                            ? DomainsScreen(
                                domains: _services!.domains,
                                social: _services!.social,
                              )
                            : const SizedBox.shrink(),
                        'vote' => _votesTabBuilt && _services != null
                            ? VotesScreen(votes: _services!.votes)
                            : const SizedBox.shrink(),
                        'search' => _searchTabBuilt && _services != null
                            ? SearchScreen(
                                search: _services!.search,
                                active: _navIndex == tabs.indexOf(tab),
                              )
                            : const SizedBox.shrink(),
                        _ => const SizedBox.shrink(),
                      },
                    if (_profileTabBuilt && me != null)
                      ProfileScreen(userId: me.id, embedded: true)
                    else
                      const SizedBox.shrink(),
                  ],
                ),
                builder: (context, child) {
                  final t = AppMotion.enter.transform(_tabTransition.value);
                  return Opacity(
                    // Never fully transparent: the outgoing surface stays
                    // legible while the new one settles in.
                    opacity: 0.72 + 0.28 * t,
                    child: FractionalTranslation(
                      translation: Offset(_tabDirection * 0.035 * (1 - t), 0),
                      child: child,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        // The composer FAB is feed-only; it scales away with the feed.
        floatingActionButton: AnimatedSwitcher(
          duration: AppMotion.normal,
          switchInCurve: AppMotion.enter,
          switchOutCurve: AppMotion.exit,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.85, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: isFeed
              ? FloatingActionButton(
                  key: const ValueKey('compose-fab'),
                  onPressed: _openComposer,
                  backgroundColor: context.enclavd.primaryButton,
                  foregroundColor: context.enclavd.primaryButtonText,
                  tooltip: 'Create post',
                  child: const FaIcon(FontAwesomeIcons.pen, size: 20),
                )
              : const SizedBox.shrink(key: ValueKey('no-compose-fab')),
        ),
        // Bottom nav driven by the server's nav rules. The member's avatar is
        // the final destination on the right and opens the profile in place.
        bottomNavigationBar: desktop
            ? null
            : AppNavBar(
                destinations: [
                  for (final tab in tabs)
                    AppNavDestination(icon: _tabIconData(tab), label: tab.text),
                ],
                selectedIndex: _navIndex,
                avatar: navAvatar,
                profileLabel: me?.username ?? 'Profile',
                profileColor: profileRankColor,
                onProfileTap: () {
                  if (me != null) _selectProfileTab(tabs);
                },
                onDestinationSelected: (index) =>
                    _selectDestination(tabs, index),
              ),
      ),
    );
  }

  /// Header actions. Above the shell breakpoint they are collected into a
  /// single grouped surface at the right of the app bar; below it they stay
  /// as loose icons, which is what the phone design expects.
  /// Website-style desktop header: menu + logo on the left, the destination
  /// links centred on the window, avatar and action cluster on the right.
  /// The centre block only stays centred when there is room for three equal
  /// thirds; below that the links follow the logo so they never collide with
  /// the actions.
  PreferredSizeWidget _buildDesktopHeader(
    List<NavLink> tabs,
    Widget? navAvatar,
  ) {
    final palette = context.enclavd;
    final menu = KeyedSubtree(
      key: _menuAnchorKey,
      child: IconButton(
        key: const ValueKey('header-menu'),
        icon: FaIcon(
          FontAwesomeIcons.bars,
          size: 20,
          color: palette.textSecondary,
        ),
        tooltip: 'Menu',
        onPressed: _openUserMenu,
      ),
    );
    final links = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < tabs.length; i++)
          _HeaderNavLink(
            icon: _tabIconData(tabs[i]),
            label: tabs[i].text,
            selected: _navIndex == i,
            onTap: () => _selectDestination(tabs, i),
          ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (navAvatar != null)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Semantics(
              button: true,
              label: 'Your profile',
              child: InkWell(
                onTap: () => _selectProfileTab(tabs),
                borderRadius: BorderRadius.circular(999),
                child:
                    Padding(padding: const EdgeInsets.all(6), child: navAvatar),
              ),
            ),
          ),
        ..._headerActions(context, true),
      ],
    );

    return PreferredSize(
      preferredSize: const Size.fromHeight(56),
      child: Material(
        color: palette.background,
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 56,
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Stack(
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: Row(
                        children: [
                          menu,
                          const SizedBox(width: 4),
                          const BrandLogo(height: 20),
                        ],
                      ),
                    ),
                    Positioned.fill(
                      child: Center(child: links),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: actions,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _headerActions(BuildContext context, bool desktop) {
    final items = <Widget>[
      // News link, moved out of the bottom navigation into the header
      // and ordered before notifications and DMs.
      if (_showNewsAction)
        Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              key: const ValueKey('header-news'),
              icon: FaIcon(
                FontAwesomeIcons.solidNewspaper,
                size: 21,
                color: context.enclavd.textSecondary,
              ),
              tooltip: 'News',
              onPressed: _openNews,
            ),
            if (_hasNewArticles)
              Positioned(
                top: 9,
                right: 9,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: context.enclavd.background,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
          ],
        ),
      // Bell notifications link (red unread badge, 99+ capped).
      if (AppConfig.enableNotifications) ...[
        Stack(
          clipBehavior: Clip.none,
          children: [
            KeyedSubtree(
              key: _bellAnchorKey,
              child: IconButton(
                icon: FaIcon(
                  FontAwesomeIcons.solidBell,
                  size: 22,
                  color: context.enclavd.textSecondary,
                ),
                tooltip: 'Notifications',
                onPressed: _openNotifications,
              ),
            ),
            if (_notifUnread > 0)
              Positioned(
                top: 2,
                right: 2,
                child: Container(
                  height: 16, // h-4 w-4
                  constraints: const BoxConstraints(minWidth: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444), // bg-red-500
                    borderRadius: BorderRadius.all(Radius.circular(999)),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _notifUnread > 99 ? '99+' : '$_notifUnread',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10, // text-[11px] at h-4
                      height: 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
      // Paper-plane messages link (red unread badge, 99+ capped).
      if (AppConfig.enableChat) ...[
        Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              icon: FaIcon(
                FontAwesomeIcons.solidPaperPlane,
                size: 22,
                color: context.enclavd.textSecondary,
              ),
              tooltip: 'Messages',
              onPressed: _openMessages,
            ),
            if (_unreadMessages > 0)
              Positioned(
                top: 2,
                right: 2,
                child: Container(
                  height: 16, // h-4 w-4
                  constraints: const BoxConstraints(minWidth: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444), // bg-red-500
                    borderRadius: BorderRadius.all(Radius.circular(999)),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _unreadMessages > 99 ? '99+' : '$_unreadMessages',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10, // text-[11px] at h-4
                      height: 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    ];
    if (!desktop) return items;
    return [
      Padding(
        padding: const EdgeInsets.only(right: 10),
        child: _HeaderActionGroup(items: items),
      ),
    ];
  }

  void _selectDestination(List<NavLink> tabs, int index) {
    if (index < 0 || index >= tabs.length) return;
    final url = tabs[index].url;
    final previous = _navIndex;
    setState(() {
      _navIndex = index;
      if (url == 'domain') {
        // Built lazily on first visit, like the votes tab.
        _domainsTabBuilt = true;
      } else if (url == 'vote') {
        // Built lazily on first visit, like the other tabs.
        _votesTabBuilt = true;
      } else if (url == 'search') {
        // The field takes focus as soon as the search tab opens.
        _searchTabBuilt = true;
      }
    });
    if (previous != index) {
      // The incoming tab enters from the side it lives on.
      _tabDirection = index > previous ? 1 : -1;
      if (!AppMotion.reduced(context)) {
        _tabTransition.forward(from: 0);
      } else {
        _tabTransition.value = 1;
      }
    }
    if (url == '') {
      // Feed tab = home: jump to the top + refresh silently.
      _jumpToTopAndRefresh();
    }
    // Tab switch = a pageview using the site's own paths.
    trackScreen(url == '' ? '/feed' : '/$url');
  }

  void _selectProfileTab(List<NavLink> tabs) {
    final index = tabs.length;
    final previous = _navIndex;
    setState(() {
      _navIndex = index;
      _profileTabBuilt = true;
    });
    if (previous != index) {
      _tabDirection = index > previous ? 1 : -1;
      if (!AppMotion.reduced(context)) {
        _tabTransition.forward(from: 0);
      } else {
        _tabTransition.value = 1;
      }
    }
    trackScreen('/profile');
  }

  FaIconData _tabIconData(NavLink tab) {
    switch (tab.url) {
      case 'domain':
        return FontAwesomeIcons.globe;
      case 'vote':
        // FA6 vote-yea glyph; the site's nav config carries no vote icon.
        return FontAwesomeIcons.checkToSlot;
      case 'search':
        return FontAwesomeIcons.magnifyingGlass;
      default: // '' = home, plus any future known page
        return FontAwesomeIcons.barsStaggered;
    }
  }

  // Wide layouts (desktop / tablet) take the site's feed shape: the
  // website's two side columns flanking a readable, centred feed column.
  // Tablet shell breakpoint. 768dp is the narrowest common tablet width
  // (iPad 9.7 in portrait); below it the phone shell is the honest fit.
  static const double _desktopBreakpoint = 768;

  Future<void> _openDiscoverDrawer() async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Trending',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, _, __) {
        final width = MediaQuery.sizeOf(dialogContext).width;
        return Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: Theme.of(dialogContext).scaffoldBackgroundColor,
            child: SizedBox(
              width: width.clamp(280.0, 340.0),
              height: double.infinity,
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 6, 4),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Trending',
                              style: TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon:
                                const FaIcon(FontAwesomeIcons.xmark, size: 16),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                        child: FeedDiscoverRail(
                          data: _discover,
                          onOpenProfile: _openProfile,
                          onOpenHashtag: _openHashtag,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openSuggestionsDrawer() async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Discover',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, _, __) {
        final width = MediaQuery.sizeOf(dialogContext).width;
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Theme.of(dialogContext).scaffoldBackgroundColor,
            child: SizedBox(
              width: width.clamp(280.0, 340.0),
              height: double.infinity,
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 6, 4),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Discover',
                              style: TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon:
                                const FaIcon(FontAwesomeIcons.xmark, size: 16),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                        child: FeedSuggestionsRail(
                          data: _discover,
                          suggestions: _suggestions,
                          busyUserId: _suggestionsBusyId,
                          onOpenProfile: _openProfile,
                          onFollowSuggestion: _followSuggestion,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = feedColumnLayoutFor(constraints.maxWidth);
        final showTrending = !layout.hasLeftRail;
        final wide = layout.hasRightRail;
        final feed = _buildFeedPane(wide: wide, showTrending: showTrending);

        if (!layout.hasRightRail) {
          // Phone/tablet-narrow: one capped, centred column. Below the cap
          // the column simply takes the window width and the feed's own
          // 12dp pane padding provides the edge inset.
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(width: layout.feedWidth, child: feed),
          );
        }

        final suggestionsRail = FeedSuggestionsRail(
          data: _discover,
          suggestions: _suggestions,
          busyUserId: _suggestionsBusyId,
          onOpenProfile: _openProfile,
          onFollowSuggestion: _followSuggestion,
          compact: layout.railWidth < 260,
        );

        if (!layout.hasLeftRail) {
          // Feed + right rail. The 44dp top inset lines the rail's first card
          // up with the first post, below the Trending toolbar row.
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: layout.pagePadding),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: layout.feedWidth, child: feed),
                SizedBox(width: layout.gap),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 44),
                    child: suggestionsRail,
                  ),
                ),
              ],
            ),
          );
        }

        return Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.pagePadding),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: FeedDiscoverRail(
                  data: _discover,
                  onOpenProfile: _openProfile,
                  onOpenHashtag: _openHashtag,
                ),
              ),
              SizedBox(width: layout.gap),
              SizedBox(width: layout.feedWidth, child: feed),
              SizedBox(width: layout.gap),
              Expanded(child: suggestionsRail),
            ],
          ),
        );
      },
    );
  }

  /// For You / Following / Latest. Switching replaces the list and starts
  /// from a fresh cursor; each surface has its own keyset shape on the API.
  void _switchSurface(FeedSurface surface) {
    if (_surface == surface || _loading) return;
    _flushImpressions();
    setState(() {
      _surface = surface;
      _posts.clear();
      _lastPage = null;
      _initialLoadDone = false;
      _error = null;
      _seenMaxId = 0;
      _showNewPostsPill = false;
      _newPostCount = 0;
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    unawaited(_loadFirst());
  }

  void _sendFeedFeedback(String targetType, int targetId, String action) {
    final services = _services;
    if (services == null) return;
    unawaited(
      services.feed
          .sendFeedback(
        targetType: targetType,
        targetId: targetId,
        action: action,
      )
          .catchError((_) {
        if (mounted) _toast('Could not update your feed.');
      }),
    );
  }

  void _recordImpression(int postId, int position, int visibleMs) {
    if (!mounted) return;
    _pendingImpressions.add(FeedImpression(
      postId: postId,
      position: position,
      visibleMs: visibleMs,
    ));
    if (_pendingImpressions.length >= 50) {
      _flushImpressions();
      return;
    }
    _impressionTimer ??= Timer(
      const Duration(seconds: 2),
      _flushImpressions,
    );
  }

  void _flushImpressions() {
    _impressionTimer?.cancel();
    _impressionTimer = null;
    if (_pendingImpressions.isEmpty) return;
    final batch = List<FeedImpression>.of(_pendingImpressions);
    _pendingImpressions.clear();
    final services = _services;
    if (services == null) return;
    unawaited(
      services.feed.recordImpressions(
        surface: _surface,
        impressions: [for (final i in batch) i.toJson()],
      ).catchError((_) {}),
    );
  }

  Widget _buildSurfaceTabs() {
    final theme = context.enclavd;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Row(
        children: [
          for (var i = 0; i < FeedSurface.values.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: Semantics(
                button: true,
                selected: _surface == FeedSurface.values[i],
                child: TextButton(
                  onPressed: () => _switchSurface(FeedSurface.values[i]),
                  style: TextButton.styleFrom(
                    backgroundColor: _surface == FeedSurface.values[i]
                        ? theme.cardSecondary
                        : Colors.transparent,
                    foregroundColor: _surface == FeedSurface.values[i]
                        ? theme.textPrimary
                        : theme.textSecondary,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text(
                    FeedSurface.values[i].label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: _surface == FeedSurface.values[i]
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The scrolling feed itself. On wide layouts the rail carries the
  /// suggestions, so the horizontal row is dropped there.
  Widget _buildFeedPane({required bool wide, required bool showTrending}) {
    final sidePadding = wide ? 4.0 : 12.0;
    if (!_initialLoadDone && _loading) {
      // Skeleton cards while the first page loads, never a bare spinner.
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: sidePadding, vertical: 8),
        children: [
          _buildSurfaceTabs(),
          const PostCardSkeleton(),
          const PostCardSkeleton(),
          const PostCardSkeleton(),
        ],
      );
    }
    if (_error != null && _posts.isEmpty) {
      return ErrorView(message: _error!, onRetry: _loadFirst);
    }
    if (_initialLoadDone && _posts.isEmpty && !_loading) {
      // Pull-to-refresh still works: the empty state lives in a ListView.
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          _buildSurfaceTabs(),
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.6,
            child: Center(
              child: AppEmptyState(
                icon: FontAwesomeIcons.solidNewspaper,
                title: 'Your feed is empty',
                message:
                    'Follow a few people, or write the first post yourself.',
                actionLabel: 'Write a post',
                actionIcon: FontAwesomeIcons.pen,
                onAction: _openComposer,
              ),
            ),
          ),
        ],
      );
    }
    final showSuggestions = !wide && _suggestions.isNotEmpty;
    const tabsOffset = 1;
    final headerOffset = tabsOffset + (showTrending ? 1 : 0);
    final suggestionsOffset = headerOffset + (showSuggestions ? 1 : 0);
    final feedbackForms = _feedback?.forms ?? const <FeedbackBanner>[];
    final hasCarousel = _showTestBanner || feedbackForms.isNotEmpty;
    final bannerOffset = suggestionsOffset + (hasCarousel ? 1 : 0);
    return Stack(
      children: [
        ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(horizontal: sidePadding, vertical: 8),
          itemCount: _posts.length + (_loading ? 1 : 0) + bannerOffset,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _buildSurfaceTabs();
            }
            if (showTrending && index == tabsOffset) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 12),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: _openDiscoverDrawer,
                      style: TextButton.styleFrom(
                        foregroundColor: context.enclavd.textSecondary,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                          side: BorderSide(color: context.enclavd.border),
                        ),
                      ),
                      icon: const FaIcon(FontAwesomeIcons.fire, size: 13),
                      label: const Text('Trending'),
                    ),
                    const Spacer(),
                    if (!wide)
                      TextButton.icon(
                        onPressed: _openSuggestionsDrawer,
                        style: TextButton.styleFrom(
                          foregroundColor: context.enclavd.textSecondary,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                            side: BorderSide(color: context.enclavd.border),
                          ),
                        ),
                        icon: const FaIcon(FontAwesomeIcons.solidCompass,
                            size: 13),
                        label: const Text('Discover'),
                      ),
                  ],
                ),
              );
            }
            if (index == headerOffset && showSuggestions) {
              return SuggestionRow(
                users: _suggestions,
                busyUserId: _suggestionsBusyId,
                onOpenProfile: _openProfile,
                onFollow: _followSuggestion,
              );
            }
            if (hasCarousel && index == suggestionsOffset) {
              return FeedbackCarousel(
                forms: feedbackForms,
                showPersonalityAlert: _showTestBanner,
                onTakeTest: _openPersonalityTest,
                onOpenForm: _openFeedback,
                onDismiss: _dismissFeedback,
              );
            }
            final postIndex = index - bannerOffset;
            if (postIndex >= _posts.length) {
              // Small inline shimmer for the next page instead of a spinner.
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: ShimmerBox(width: 160, height: 22)),
              );
            }
            return FeedImpressionDetector(
              // Key by post id so a refresh never reuses a card's State
              // for a different post.
              key: ValueKey(_posts[postIndex].id),
              postId: _posts[postIndex].id,
              position: postIndex,
              onImpression: _recordImpression,
              child: PostCard(
                post: _posts[postIndex],
                apiBaseUrl: AppConfig.apiBaseUrl,
                social: _services!.social,
                onEditPost: _editPost,
                onDeletePost: _deletePost,
                onPostUpdated: _postUpdated,
                onFeedFeedback: _sendFeedFeedback,
              ),
            );
          },
        ),
        // Pill floats above the list; hidden state keeps its entrance animation.
        Positioned(
          top: 8,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: !_showNewPostsPill,
            child: AnimatedSlide(
              offset: _showNewPostsPill ? Offset.zero : const Offset(0, -0.5),
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              child: AnimatedOpacity(
                opacity: _showNewPostsPill ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                child: Center(
                  child: _NewPostsPill(
                    count: _newPostCount,
                    onTap: _loadNewPosts,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Highest post id seen, kept monotonic so nothing is re-offered.
int feedMaxPostId(Iterable<Post> posts, int floor) =>
    posts.fold<int>(floor, (m, p) => p.id > m ? p.id : m);

/// newly fetched page posts not already on screen.
List<Post> feedAppendPosts(List<Post> current, List<Post> incoming) {
  final known = {for (final p in current) p.id};
  return [
    for (final p in incoming)
      if (!known.contains(p.id)) p,
  ];
}

/// Server feed order: (feed_score, id) DESC - negative when [a] ranks
/// above [b]. Null scores rank below every real score (defensive; the
/// feed API always ships a score).
int feedRankCompare(Post a, Post b) {
  final sa = a.feedScore;
  final sb = b.feedScore;
  if (sa != null && sb != null && sa != sb) return sb.compareTo(sa);
  if (sa == null && sb != null) return 1;
  if (sb == null && sa != null) return -1;
  return b.id.compareTo(a.id);
}

/// Merge [incoming] into the loaded ranked list so the result stays one
/// coherent (feed_score, id) DESC sequence - the exact order a ranked
/// first page produces. Duplicate ids (a keyset page re-returning a
/// boundary row) are kept once.
List<Post> feedMergeRanked(List<Post> current, List<Post> incoming) {
  final result = <Post>[];
  final seen = <int>{};
  var i = 0;
  var j = 0;
  while (i < current.length || j < incoming.length) {
    final Post next;
    if (i >= current.length) {
      next = incoming[j++];
    } else if (j >= incoming.length) {
      next = current[i++];
    } else {
      next = feedRankCompare(current[i], incoming[j]) <= 0
          ? current[i++]
          : incoming[j++];
    }
    if (seen.add(next.id)) result.add(next);
  }
  return result;
}

/// Delta posts genuinely new: never shown (id > [seenMaxId]) and not on screen.
List<Post> pillEligiblePosts(
  List<Post> delta,
  List<Post> onScreen,
  int seenMaxId,
) {
  final onScreenIds = {for (final p in onScreen) p.id};
  return [
    for (final p in delta)
      if (p.id > seenMaxId && !onScreenIds.contains(p.id)) p,
  ];
}

class _NewPostsPill extends StatelessWidget {
  const _NewPostsPill({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label =
        count == 1 ? '\u{2B07} 1 new post' : '\u{2B07} $count new posts';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Ink(
          decoration: BoxDecoration(
            // Primary button look: blue fill, white label.
            color: context.enclavd.primaryButton,
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Text(
            label,
            style: TextStyle(
              color: context.enclavd.primaryButtonText,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }
}

class _MaintenanceBanner extends StatelessWidget {
  const _MaintenanceBanner({required this.config});

  final MaintenanceConfig config;

  @override
  Widget build(BuildContext context) {
    final amber = context.enclavd.warning;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: amber.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FaIcon(FontAwesomeIcons.screwdriverWrench, size: 14, color: amber),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Maintenance Mode',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  'The site is currently in maintenance mode.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.enclavd.textSecondary,
                  ),
                ),
                if (config.reason.isNotEmpty || config.estTime.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (config.reason.isNotEmpty) 'Reason: ${config.reason}',
                      if (config.estTime.isNotEmpty) 'Ends: ${config.estTime}',
                    ].join('  -  '),
                    style: TextStyle(
                      fontSize: 11,
                      color: context.enclavd.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Groups the header's icon buttons into one surface on desktop widths, so
/// the news / notifications / messages cluster reads as a toolbar instead
/// of three loose glyphs pinned to the edge.
class _HeaderActionGroup extends StatelessWidget {
  const _HeaderActionGroup({required this.items});

  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final children = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) {
        children.add(
          Container(width: 1, height: 18, color: palette.divider),
        );
      }
      children.add(items[i]);
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      // Tighten the buttons inside the group so the cluster stays compact
      // enough to leave the header nav its room on small desktop widths.
      child: IconButtonTheme(
        data: const IconButtonThemeData(
          style: ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size(38, 40)),
            padding: WidgetStatePropertyAll(EdgeInsets.zero),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

/// One destination in the desktop header: a text link with a bottom accent
/// when selected, mirroring the website's top navigation.
class _HeaderNavLink extends StatelessWidget {
  const _HeaderNavLink({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final FaIconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? palette.link : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FaIcon(
              icon,
              size: 12,
              color: selected ? palette.link : palette.textSecondary,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
