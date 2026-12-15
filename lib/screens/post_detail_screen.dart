import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../api/feed_service.dart';
import '../config/app_config.dart';
import '../main.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/error_view.dart';
import '../widgets/post_card.dart';
import '../widgets/shimmer.dart';
import '../widgets/ui/desktop_frame.dart';
import 'compose_screen.dart';
import '../services/analytics_service.dart';

class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({super.key, required this.postId});

  final int postId;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  AppServices? _services;
  Post? _post;
  bool _loading = true;
  String? _error;

  /// The card owns the like/comment state it shows; hold its copy here so a
  /// rebuild of the card (it is thrown away and rebuilt like any other) keeps
  /// what the viewer did.
  void _postUpdated(Post post) {
    setState(() => _post = post);
  }

  @override
  void initState() {
    super.initState();
    trackScreen('/post');
    trackEvent('post_open', props: {'post_id': widget.postId});
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    if (_services == null) {
      try {
        // Bounded: a container build that never returns has to land in the
        // error state with a retry, not leave the skeleton up forever.
        _services =
            await AppServices.create().timeout(AppConfig.receiveTimeout);
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Could not load the post.';
        });
        return;
      }
    }
    final services = _services!;
    try {
      final post = await services.feed.fetchPost(widget.postId);
      if (!mounted) return;
      setState(() {
        _post = post;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 401) {
        await services.apiClient.clearSession();
        if (mounted) {
          Navigator.of(context).pushNamedAndRemoveUntil('/login', (_) => false);
        }
        return;
      }
      setState(() {
        _loading = false;
        _error = e.status == 404
            ? 'This post does not exist.'
            : (e.message.isNotEmpty ? e.message : 'Could not load the post.');
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the post.';
      });
    }
  }

  Future<void> _editPost(Post post) async {
    final saved = await ComposeScreen.open(context, post: post);
    if (saved == true && mounted) _load();
  }

  Future<void> _deletePost(Post post) async {
    final services = _services;
    if (services == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this post?'),
        content: const Text('This cannot be undone. The post and its image '
            '(if any) will be permanently removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Delete',
                style: TextStyle(color: context.enclavd.likeActive)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await services.posts.deletePost(postId: post.id, content: post.content);
      if (!mounted) return;
      _toast('Post deleted');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast('Could not delete the post.');
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Post')),
      // Desktop gets the feed's centred column instead of a card stretched
      // across the whole window.
      body: SafeArea(
        child: DesktopFrame(maxWidth: 640, child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    final error = _error;
    if (error != null) {
      return ErrorView(message: error, onRetry: _load);
    }
    final post = _post;
    if (_loading || post == null) {
      // First load: skeleton cards like the feed (no bare spinner).
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        children: const [PostCardSkeleton()],
      );
    }
    final services = _services!;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      children: [
        PostCard(
          key: ValueKey(post.id),
          post: post,
          apiBaseUrl: AppConfig.apiBaseUrl,
          // The feed crops tall images to fill the card; an opened post
          // shows the photo whole.
          cropMedia: false,
          social: services.social,
          onEditPost: _editPost,
          onDeletePost: _deletePost,
          onPostUpdated: _postUpdated,
        ),
      ],
    );
  }
}
