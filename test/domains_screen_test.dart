import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/api/api_client.dart';
import 'package:enclavd/api/domains_service.dart';
import 'package:enclavd/api/feed_service.dart'; // Post
import 'package:enclavd/screens/domains_screen.dart';
import 'package:enclavd/services/sound_service.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/domain_thread_row.dart';
import 'package:enclavd/widgets/enclavd_image.dart';
import 'package:enclavd/widgets/shimmer.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

class _FakeDomains extends DomainsService {
  _FakeDomains({this.flat = const [], this.pages = const {}})
      : super(
            ApiClient(store: _NoopStore(), apiBaseUrl: 'https://example.com'));

  final List<DomainCategory> flat;

  /// Feed pages keyed by the filter ('all', or the selected domain id).
  final Map<String, DomainFeedPage> pages;

  Completer<void>? gate;
  Set<int> lastFeedDomainIds = const {};
  String lastFeedKey = 'all';
  int feedCalls = 0;
  bool failFeed = false;

  @override
  Future<List<DomainCategory>> board() async {
    final g = gate;
    if (g != null) await g.future;
    return flat;
  }

  @override
  Future<DomainFeedPage> feed({
    Set<int> domainIds = const {},
    int limit = 20,
    int offset = 0,
  }) async {
    final g = gate;
    if (g != null) await g.future;
    if (failFeed) throw const ApiException('Network unreachable');
    lastFeedDomainIds = Set<int>.from(domainIds);
    lastFeedKey = _key(domainIds);
    feedCalls++;
    return pages[lastFeedKey] ??
        const DomainFeedPage(threads: [], total: 0, hasMore: false);
  }

  static String _key(Set<int> ids) {
    if (ids.isEmpty) return 'all';
    final sorted = ids.toList()..sort();
    return sorted.join(',');
  }
}

class _NoopStore implements SessionStore {
  @override
  Future<void> clear() async {}

  @override
  Future<List<SessionCookie>> load() async => const [];

  @override
  Future<void> save(List<SessionCookie> cookies) async {}
}

DomainCategory _cat({
  int id = 3,
  String name = 'Entertainment',
  String? parent,
  String icon = 'fa-fire',
  String color = '#f59e0b',
}) =>
    DomainCategory(
      id: id,
      name: name,
      slug: name.toLowerCase().replaceAll(' ', '-'),
      parent: parent == null ? null : int.parse(parent),
      displayOrder: id,
      icon: icon,
      color: color,
      postCount: 0,
    );

Post _post(
  int id, {
  String username = 'Developer',
  List<String> images = const [],
}) =>
    Post(
      id: id,
      content: 'Title line\nBody text here',
      createdAt: '2026-08-30 10:00:00',
      feedScore: null,
      likeCount: 1,
      commentCount: 2,
      userLiked: false,
      warningCount: 0,
      username: username,
      profilePictureUrl: '/assets/default-avatar.png',
      personalityType: null,
      isActive: 'true',
      rank: 'Member',
      image: images.isEmpty ? null : images.first,
      images: images,
    );

DomainThread _thread(
  int id, {
  String domain = 'General',
  String domainIcon = 'fa-lightbulb',
  String? lastReplyUser,
  List<String> images = const [],
}) =>
    DomainThread(
      post: _post(id, images: images),
      domainSlug: domain.toLowerCase().replaceAll(' ', '-'),
      domainName: domain,
      domainIcon: domainIcon,
      lastReplyAt: lastReplyUser == null ? null : '2026-08-30 11:22:00',
      lastReplyUsername: lastReplyUser,
      lastReplyRank: 'Member',
      lastReplyActive: 'true',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // audioplayers has no platform channel under flutter test; the like
    // sound would throw an unhandled MissingPluginException.
    SoundService.muted = true;
  });

  Widget wrap(Widget child) => MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(body: child),
      );

  testWidgets('shows skeletons while the board and feed load', (tester) async {
    final gate = Completer<void>();
    final service = _FakeDomains(flat: [_cat(id: 1, name: 'General')])
      ..gate = gate;

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    expect(find.byType(ShimmerBox), findsWidgets);

    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('LATEST POSTS'), findsOneWidget);
    expect(find.text('All domains'), findsOneWidget);
    expect(find.text('THE FORUM'), findsNothing);
    expect(find.text('Domains'), findsNothing);
  });

  testWidgets('renders the community rail and ledger feed rows',
      (tester) async {
    final service = _FakeDomains(
      flat: [
        _cat(id: 1, name: 'General', icon: 'fa-lightbulb'),
        _cat(id: 3, name: 'Entertainment', icon: 'fa-fire'),
      ],
      pages: {
        'all': DomainFeedPage(
          threads: [
            _thread(
              218,
              domain: 'General',
              domainIcon: 'fa-lightbulb',
              lastReplyUser: 'Developer',
            ),
          ],
          total: 1,
          hasMore: false,
        ),
      },
    );

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));

    // The rail is one community per tile, with the whole forum first.
    expect(find.text('All domains'), findsOneWidget);
    expect(find.text('General'), findsWidgets); // tile + row kicker
    expect(find.text('Entertainment'), findsOneWidget);
    // Row: one excerpt + last reply with author.
    expect(find.text('Title line Body text here'), findsOneWidget);
    expect(find.textContaining('Last reply'), findsOneWidget);
    expect(find.textContaining('@Developer'), findsOneWidget);
  });

  testWidgets('a row reads as one compact forum excerpt', (tester) async {
    final service = _FakeDomains(
      flat: [_cat(id: 1, name: 'General')],
      pages: {
        'all': DomainFeedPage(
          threads: [_thread(218, lastReplyUser: 'Developer')],
          total: 1,
          hasMore: false,
        ),
      },
    );

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));

    final row = find.byType(DomainThreadRow);
    final excerpt = find.text('Title line Body text here');
    expect(excerpt, findsOneWidget);
    final excerptText = tester.widget<Text>(excerpt);
    expect(excerptText.maxLines, 3);
    expect(excerptText.overflow, TextOverflow.ellipsis);

    // Author sits top-left, community top-right on the same line.
    final author = tester
        .getTopLeft(find.descendant(of: row, matching: find.text('Developer')));
    final domain = tester
        .getTopLeft(find.descendant(of: row, matching: find.text('General')));
    expect((domain.dy - author.dy).abs(), lessThan(8));
    expect(domain.dx, greaterThan(author.dx));

    // The like control is inline, below the excerpt, and always solid.
    final heart = find.descendant(
      of: row,
      matching: findFa(FontAwesomeIcons.solidHeart),
    );
    expect(heart, findsOneWidget);
    expect(findFa(FontAwesomeIcons.heart), findsNothing);
    expect(tester.getTopLeft(heart).dy,
        greaterThan(tester.getTopLeft(excerpt).dy));
  });

  testWidgets('image threads show a full-width preview and shorter text',
      (tester) async {
    final service = _FakeDomains(
      flat: [_cat(id: 1, name: 'General')],
      pages: {
        'all': DomainFeedPage(
          threads: [
            _thread(
              218,
              lastReplyUser: 'Developer',
              images: const ['photo.jpg', 'second.jpg'],
            ),
          ],
          total: 1,
          hasMore: false,
        ),
      },
    );

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));

    final previewFinder = find.byWidgetPredicate(
      (w) => w is EnclavdImage && w.url.contains('photo.jpg'),
    );
    expect(previewFinder, findsOneWidget);
    final preview = tester.widget<EnclavdImage>(previewFinder);
    expect(preview.fit, BoxFit.cover);
    final previewSize = tester.getSize(previewFinder);
    expect(previewSize.width, greaterThan(250));
    expect(previewSize.height, greaterThan(100));
    expect(tester.getTopLeft(previewFinder).dx, greaterThan(0));
    expect(tester.getTopRight(previewFinder).dx, lessThan(800));

    final excerpt = tester.widget<Text>(find.text('Title line Body text here'));
    expect(excerpt.maxLines, 2);
  });

  testWidgets('selecting a community filters the feed to that domain',
      (tester) async {
    final service = _FakeDomains(
      flat: [
        _cat(id: 1, name: 'General'),
        _cat(id: 3, name: 'Entertainment'),
      ],
      pages: {
        'all': DomainFeedPage(
          threads: [_thread(218)],
          total: 2,
          hasMore: false,
        ),
        '3': DomainFeedPage(
          threads: [
            _thread(
              188,
              domain: 'Movies & TV',
              domainIcon: 'fa-film',
            ),
          ],
          total: 1,
          hasMore: false,
        ),
      },
    );

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Title line Body text here'), findsOneWidget);

    await tester.tap(find.text('Entertainment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(service.lastFeedDomainIds, {3});
    expect(find.text('IN ENTERTAINMENT'), findsOneWidget);
    expect(find.text('1 thread'), findsWidgets);
    expect(
        find.text('Title line Body text here'), findsOneWidget); // filtered row
  });

  testWidgets('tapping a feed row opens the thread via the builder seam',
      (tester) async {
    final service = _FakeDomains(
      flat: [_cat(id: 1, name: 'General')],
      pages: {
        'all': DomainFeedPage(
          threads: [_thread(218, lastReplyUser: 'Developer')],
          total: 1,
          hasMore: false,
        ),
      },
    );
    final opened = <int>[];

    await tester.pumpWidget(wrap(DomainsScreen(
      domains: service,
      threadBuilder: (thread) {
        opened.add(thread.post.id);
        return const Scaffold(body: Text('THREAD SCREEN'));
      },
    )));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Title line Body text here'));
    await tester.pumpAndSettle();
    expect(opened, [218]);
    expect(find.text('THREAD SCREEN'), findsOneWidget);
  });

  testWidgets('subdomains stay collapsed until their domain is picked',
      (tester) async {
    final service = _FakeDomains(
      flat: [
        _cat(id: 1, name: 'General', icon: 'fa-lightbulb'),
        _cat(id: 3, name: 'Entertainment', icon: 'fa-fire'),
        _cat(id: 5, name: 'Movies', parent: '3', icon: 'fa-film'),
      ],
      pages: {
        'all': DomainFeedPage(
          threads: [_thread(218, domain: 'General')],
          total: 1,
          hasMore: false,
        ),
        '3': DomainFeedPage(
          threads: [_thread(300, domain: 'Music')],
          total: 1,
          hasMore: false,
        ),
        '5': DomainFeedPage(
          threads: [_thread(310, domain: 'Cinema')],
          total: 1,
          hasMore: false,
        ),
      },
    );

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));

    // Collapsed: only the root domains are on the rail.
    expect(find.text('Entertainment'), findsOneWidget);
    expect(find.text('Movies'), findsNothing);

    await tester.tap(find.text('Entertainment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(service.lastFeedDomainIds, {3});
    expect(find.text('Movies'), findsOneWidget);
    expect(find.text('SUBDOMAINS'), findsOneWidget);
    expect(find.text('IN ENTERTAINMENT'), findsOneWidget);

    // A subdomain replaces the selection; the API expands the subtree.
    await tester.tap(find.text('Movies'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(service.lastFeedDomainIds, {5});
    expect(find.text('IN MOVIES'), findsOneWidget);

    // "All" in the subdomain bar returns to the parent domain.
    await tester.tap(find.text('All'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.lastFeedDomainIds, {3});
    expect(find.text('IN ENTERTAINMENT'), findsOneWidget);

    // The leading tile clears back to the whole forum.
    await tester.tap(find.text('All domains'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.lastFeedDomainIds, isEmpty);
    expect(find.text('LATEST POSTS'), findsOneWidget);
    expect(find.text('Movies'), findsNothing);
  });

  testWidgets('switching communities replaces the previous filter',
      (tester) async {
    final service = _FakeDomains(
      flat: [
        _cat(id: 1, name: 'General'),
        _cat(id: 3, name: 'Entertainment'),
      ],
      pages: {
        'all': DomainFeedPage(
          threads: [_thread(218, domain: 'Random')],
          total: 9,
          hasMore: false,
        ),
        '1': DomainFeedPage(
          threads: [_thread(400, domain: 'Crossover')],
          total: 7,
          hasMore: false,
        ),
        '3': DomainFeedPage(
          threads: [_thread(401, domain: 'Cinema')],
          total: 4,
          hasMore: false,
        ),
      },
    );

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('General'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.lastFeedDomainIds, {1});
    expect(find.text('7 threads'), findsWidgets);

    await tester.tap(find.text('Entertainment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.lastFeedDomainIds, {3});
    expect(service.lastFeedKey, '3');
    expect(find.text('IN ENTERTAINMENT'), findsOneWidget);

    await tester.tap(find.text('All domains'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.lastFeedDomainIds, isEmpty);
    expect(find.text('LATEST POSTS'), findsOneWidget);
  });

  testWidgets('a failed feed keeps the rail mounted and offers a retry',
      (tester) async {
    final service = _FakeDomains(flat: [_cat(id: 1, name: 'General')])
      ..failFeed = true;

    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('General'), findsOneWidget);
    expect(find.text('The forum could not be reached'), findsOneWidget);
    expect(find.text('Network unreachable'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('No threads here yet'), findsNothing);
  });

  testWidgets('empty feed shows the empty state', (tester) async {
    final service = _FakeDomains(flat: [_cat(id: 1, name: 'General')]);
    await tester.pumpWidget(wrap(DomainsScreen(domains: service)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('No threads here yet'), findsOneWidget);
  });
}

/// FaIcon stores FaIconData as plain IconData; compare code points (11.x quirk).
Finder findFa(FaIconData icon) => find.byWidgetPredicate(
      (w) =>
          w is FaIcon &&
          w.icon != null &&
          w.icon!.codePoint == icon.codePoint &&
          w.icon!.fontFamily == icon.fontFamily,
    );
