import 'api_client.dart';
import '../utils/html_entities.dart';

/// Carousel slides from a post payload: the API's `images` list, or the
/// single `image` field when `images` is absent or empty (a payload from a
/// server that predates the carousel, or a text-only post that carries
/// neither).
List<String> postImages(Map<String, dynamic> json) {
  final raw = json['images'];
  final slides = <String>[];
  if (raw is List) {
    for (final value in raw) {
      if (value is String && value.isNotEmpty) slides.add(value);
    }
  }
  if (slides.isEmpty) {
    final single = json['image'];
    if (single is String && single.isNotEmpty) slides.add(single);
  }
  return slides;
}

class Post {
  const Post({
    required this.id,
    this.authorId = 0,
    required this.content,
    required this.createdAt,
    this.editedAt,
    required this.feedScore,
    this.feedReason,
    required this.likeCount,
    this.igniteCount = 0,
    required this.commentCount,
    required this.userLiked,
    this.userIgnited = false,
    required this.warningCount,
    required this.username,
    required this.profilePictureUrl,
    required this.personalityType,
    required this.isActive,
    required this.rank,
    required this.image,
    this.images = const [],
    this.isOwner = false,
    this.lastReplyAt,
    this.lastReplyUsername,
    this.lastReplyRank,
    this.lastReplyActive,
    this.hasDomain = false,
    this.domainBy = 0,
    this.promoterUsername,
    this.domainName,
    this.domainSlug,
  });

  final int id;
  final int authorId;
  final String content;
  final String createdAt;

  /// Last edit stamp (raw db time). Null when the post was never edited, and
  /// for every post written before the column existed.
  final String? editedAt;
  final double? feedScore;

  /// Short human-readable explanation of the personalization signals
  /// behind this post (follow, author affinity, topic affinity), or null
  /// when the server has no specific reason to show.
  final String? feedReason;
  final int likeCount;
  final int igniteCount;
  final int commentCount;
  final bool userLiked;

  /// The viewer spent a daily ignite on this post (feed-grade flag, same
  /// place as [userLiked]; the API emits `user_ignited`).
  final bool userIgnited;
  final int warningCount;
  final String username;
  final String profilePictureUrl;
  final String? personalityType;
  final String isActive;
  final String rank;
  final String? image;

  /// Every image in the post, in slide order. Empty for a text-only post;
  /// a single-image post (or one from a server that predates the carousel)
  /// carries one entry, so the UI can always render this list.
  final List<String> images;
  final bool isOwner;
  final String? lastReplyAt;
  final String? lastReplyUsername;
  final String? lastReplyRank;
  final String? lastReplyActive;

  // Domain context (feed API emits these for charted posts).
  final bool hasDomain;
  final int domainBy;
  final String? promoterUsername;
  final String? domainName;
  final String? domainSlug;

  factory Post.fromJson(Map<String, dynamic> json) => Post(
        id: (json['id'] as num?)?.toInt() ?? 0,
        authorId: (json['author_id'] as num?)?.toInt() ?? 0,
        content: decodeHtmlEntities(json['content'] as String? ?? ''),
        createdAt: json['created_at'] as String? ?? '',
        editedAt: (json['edited_at'] as String?)?.isNotEmpty == true
            ? json['edited_at'] as String
            : null,
        feedScore: (json['feed_score'] as num?)?.toDouble(),
        feedReason: (json['feed_reason'] as String?)?.isNotEmpty == true
            ? json['feed_reason'] as String
            : null,
        likeCount: (json['like_count'] as num?)?.toInt() ?? 0,
        igniteCount: (json['ignite_count'] as num?)?.toInt() ?? 0,
        commentCount: (json['comment_count'] as num?)?.toInt() ?? 0,
        userLiked: json['user_liked'] as bool? ?? false,
        userIgnited: json['user_ignited'] as bool? ?? false,
        warningCount: (json['warning_count'] as num?)?.toInt() ?? 0,
        username: json['username'] as String? ?? '',
        profilePictureUrl: json['profile_picture_url'] as String? ??
            '/assets/default-avatar.png',
        personalityType: json['personality_type'] as String?,
        isActive: json['is_active'] as String? ?? 'true',
        rank: json['rank'] as String? ?? 'Member',
        image: json['image'] as String?,
        images: postImages(json),
        isOwner: json['is_owner'] as bool? ?? false,
        // Domain thread OP payload: last activity line (web parity).
        lastReplyAt: json['last_reply_at'] as String?,
        lastReplyUsername: json['last_reply_username'] as String?,
        lastReplyRank: json['last_reply_rank'] as String?,
        lastReplyActive: json['last_reply_active'] as String?,
        hasDomain: json['has_domain'] as bool? ?? false,
        domainBy: (json['domain_by'] as num?)?.toInt() ?? 0,
        promoterUsername: json['promoter_username'] as String?,
        domainName: json['domain_name'] as String?,
        domainSlug: json['domain_slug'] as String?,
      );

  bool get isBlocked => isActive == 'false';

  /// The engagement a viewer can change under a card: liked, comment and
  /// ignite. Everything else about a post is fixed once it is loaded (an edit
  /// refetches), so this is the whole override set.
  Post copyWithEngagement({
    int? likeCount,
    int? commentCount,
    bool? userLiked,
    int? igniteCount,
    bool? userIgnited,
  }) =>
      Post(
        id: id,
        authorId: authorId,
        content: content,
        createdAt: createdAt,
        editedAt: editedAt,
        feedScore: feedScore,
        feedReason: feedReason,
        likeCount: likeCount ?? this.likeCount,
        igniteCount: igniteCount ?? this.igniteCount,
        commentCount: commentCount ?? this.commentCount,
        userLiked: userLiked ?? this.userLiked,
        userIgnited: userIgnited ?? this.userIgnited,
        warningCount: warningCount,
        username: username,
        profilePictureUrl: profilePictureUrl,
        personalityType: personalityType,
        isActive: isActive,
        rank: rank,
        image: image,
        images: images,
        isOwner: isOwner,
        lastReplyAt: lastReplyAt,
        lastReplyUsername: lastReplyUsername,
        lastReplyRank: lastReplyRank,
        lastReplyActive: lastReplyActive,
        hasDomain: hasDomain,
        domainBy: domainBy,
        promoterUsername: promoterUsername,
        domainName: domainName,
        domainSlug: domainSlug,
      );

  /// Slides to render: [images], or the single [image] when the post was
  /// built without the list (older code paths and tests).
  List<String> get galleryImages => images.isNotEmpty
      ? images
      : (image != null && image!.isNotEmpty ? [image!] : const []);
}

class FeedPage {
  const FeedPage({
    required this.posts,
    required this.hasMore,
    required this.lastScore,
    required this.lastId,
    this.lastCreatedAt,
    this.total,
  });

  final List<Post> posts;
  final bool hasMore;
  final double? lastScore;
  final int? lastId;
  final String? lastCreatedAt;
  final int? total;

  bool get isEmpty => posts.isEmpty;

  factory FeedPage.fromJson(Map<String, dynamic> json) {
    final rawPosts = json['posts'] as List<dynamic>? ?? const [];
    return FeedPage(
      posts: [
        for (final p in rawPosts)
          if (p is Map<String, dynamic>) Post.fromJson(p),
      ],
      hasMore: json['has_more'] as bool? ?? false,
      lastScore: (json['last_score'] as num?)?.toDouble(),
      lastId: (json['last_id'] as num?)?.toInt(),
      lastCreatedAt: json['last_created_at'] as String?,
      total: (json['total'] as num?)?.toInt(),
    );
  }
}

/// The three feed surfaces the API understands. Ranked surfaces paginate
/// on (score, id); Latest paginates on (created_at, id).
enum FeedSurface {
  forYou('for_you', 'For You'),
  following('following', 'Following'),
  latest('latest', 'Latest');

  const FeedSurface(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

class FeedImpression {
  const FeedImpression({
    required this.postId,
    required this.position,
    required this.visibleMs,
  });

  final int postId;
  final int position;
  final int visibleMs;

  Map<String, dynamic> toJson() => {
        'post_id': postId,
        'position': position,
        'visible_ms': visibleMs,
      };
}

class FeedService {
  FeedService(this._api);

  final ApiClient _api;

  Future<FeedPage> firstPage({
    int limit = 10,
    FeedSurface surface = FeedSurface.forYou,
  }) =>
      _fetch(limit: limit, surface: surface);

  Future<FeedPage> nextPage(
    FeedPage previous, {
    int limit = 10,
    FeedSurface surface = FeedSurface.forYou,
  }) {
    if (!previous.hasMore) {
      throw const ApiException('No more posts');
    }
    if (surface == FeedSurface.latest) {
      if (previous.lastCreatedAt == null || previous.lastId == null) {
        throw const ApiException('No more posts');
      }
      return _fetch(
        limit: limit,
        surface: surface,
        lastCreatedAt: previous.lastCreatedAt,
        lastId: previous.lastId,
      );
    }
    if (previous.lastScore == null || previous.lastId == null) {
      throw const ApiException('No more posts');
    }
    return _fetch(
      limit: limit,
      surface: surface,
      lastScore: previous.lastScore,
      lastId: previous.lastId,
    );
  }

  Future<FeedPage> userPosts(
    int userId, {
    int limit = 10,
    String? lastCreatedAt,
    int? lastId,
  }) async {
    final json = await _api.getJson('/api/v1/posts', query: {
      'user_id': '$userId',
      'limit': '$limit',
      if (lastCreatedAt != null) 'last_created_at': lastCreatedAt,
      if (lastId != null) 'last_id': '$lastId',
    });
    return FeedPage.fromJson(json);
  }

  Future<FeedPage> tagPosts(
    String tag, {
    int limit = 10,
    String? lastCreatedAt,
    int? lastId,
  }) async {
    final json = await _api.getJson('/api/v1/posts', query: {
      'tag': tag,
      'limit': '$limit',
      if (lastCreatedAt != null) 'last_created_at': lastCreatedAt,
      if (lastId != null) 'last_id': '$lastId',
    });
    return FeedPage.fromJson(json);
  }

  /// A single post by id
  Future<Post> fetchPost(int postId) async {
    final json =
        await _api.getJson('/api/v1/posts', query: {'post_id': '$postId'});
    final raw = json['post'];
    if (raw is! Map<String, dynamic>) {
      throw const ApiException('Invalid post response');
    }
    return Post.fromJson(raw);
  }

  Future<FeedPage> newerThan(
    int afterId, {
    int limit = 10,
    FeedSurface surface = FeedSurface.forYou,
  }) async {
    final json = await _api.getJson('/api/v1/posts', query: {
      'after_id': '$afterId',
      'limit': '$limit',
      'surface': surface.apiValue,
    });
    return FeedPage.fromJson(json);
  }

  /// Records cards the viewer actually saw. Fire-and-forget from the
  /// screen's perspective; failures must never interrupt scrolling.
  Future<void> recordImpressions({
    required FeedSurface surface,
    required List<Map<String, dynamic>> impressions,
  }) async {
    if (impressions.isEmpty) return;
    await _api.postJson('/api/v1/feed_impressions', {
      'surface': surface.apiValue,
      'impressions': impressions,
    });
  }

  /// "Show less" / "hide" for a post, author, or tag.
  Future<void> sendFeedback({
    required String targetType,
    required int targetId,
    String action = 'less',
  }) async {
    await _api.postJson('/api/v1/feed_feedback', {
      'target_type': targetType,
      'target_id': targetId,
      'action': action,
    });
  }

  Future<FeedPage> _fetch({
    int limit = 10,
    FeedSurface surface = FeedSurface.forYou,
    double? lastScore,
    int? lastId,
    String? lastCreatedAt,
  }) async {
    final json = await _api.getJson('/api/v1/posts', query: {
      'limit': '$limit',
      'surface': surface.apiValue,
      if (lastScore != null) 'last_score': '$lastScore',
      if (lastCreatedAt != null) 'last_created_at': lastCreatedAt,
      if (lastId != null) 'last_id': '$lastId',
    });
    return FeedPage.fromJson(json);
  }
}
