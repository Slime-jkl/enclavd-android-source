import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/feedback_service.dart';
import '../theme/enclavd_theme.dart';
import 'ui/app_button.dart';
import 'ui/app_surface.dart';
import 'ui/mouse_swipe_scroll_behavior.dart';

/// One-at-a-time alert/feedback carousel for the top of the feed. The
/// personality-test alert leads when the viewer still needs it; the rest
/// are targeted survey cards. Swipe or use the arrows to change slides.
class FeedbackCarousel extends StatefulWidget {
  const FeedbackCarousel({
    super.key,
    required this.forms,
    required this.showPersonalityAlert,
    required this.onTakeTest,
    required this.onOpenForm,
    required this.onDismiss,
  });

  final List<FeedbackBanner> forms;
  final bool showPersonalityAlert;
  final VoidCallback onTakeTest;
  final void Function(FeedbackBanner form) onOpenForm;
  final Future<void> Function(FeedbackBanner form) onDismiss;

  @override
  State<FeedbackCarousel> createState() => _FeedbackCarouselState();
}

class _FeedbackCarouselState extends State<FeedbackCarousel> {
  late final PageController _controller;
  int _page = 0;
  int? _dismissingId;

  int get _slideCount =>
      widget.forms.length + (widget.showPersonalityAlert ? 1 : 0);

  @override
  void initState() {
    super.initState();
    _controller = PageController();
  }

  @override
  void didUpdateWidget(covariant FeedbackCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_page >= _slideCount && _slideCount > 0) {
      _page = _slideCount - 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.hasClients) {
          _controller.jumpToPage(_page);
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int page) {
    if (page < 0 || page >= _slideCount || page == _page) return;
    _controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _dismiss(FeedbackBanner form) async {
    if (_dismissingId != null) return;
    setState(() => _dismissingId = form.id);
    await widget.onDismiss(form);
    if (mounted) setState(() => _dismissingId = null);
  }

  String get _label {
    if (widget.forms.isEmpty) return 'Alerts';
    if (!widget.showPersonalityAlert) return 'Feedback';
    return 'Alerts & feedback';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final slides = <Widget>[
      if (widget.showPersonalityAlert)
        _AlertCard(onTakeTest: widget.onTakeTest),
      for (final form in widget.forms)
        _SurveyCard(
          form: form,
          dismissing: _dismissingId == form.id,
          onOpen: () => widget.onOpenForm(form),
          onDismiss: () => _dismiss(form),
        ),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 2, 0, 10),
            child: Row(
              children: [
                FaIcon(
                  widget.showPersonalityAlert
                      ? FontAwesomeIcons.solidBell
                      : FontAwesomeIcons.solidCommentDots,
                  size: 13,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    _label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                    ),
                  ),
                ),
                if (_slideCount > 1) ...[
                  Text(
                    '${_page + 1} / $_slideCount',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Opacity(
                    opacity: _page > 0 ? 1 : 0.3,
                    child: AppIconButton(
                      key: const Key('feedback-prev'),
                      icon: FontAwesomeIcons.angleLeft,
                      tooltip: 'Previous',
                      size: 28,
                      onPressed: _page > 0 ? () => _goTo(_page - 1) : null,
                    ),
                  ),
                  Opacity(
                    opacity: _page < _slideCount - 1 ? 1 : 0.3,
                    child: AppIconButton(
                      key: const Key('feedback-next'),
                      icon: FontAwesomeIcons.angleRight,
                      tooltip: 'Next',
                      size: 28,
                      onPressed: _page < _slideCount - 1
                          ? () => _goTo(_page + 1)
                          : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(
            height: 228,
            child: ScrollConfiguration(
              behavior: const MouseSwipeScrollBehavior(),
              child: PageView.builder(
                key: const Key('feedback-carousel'),
                controller: _controller,
                itemCount: slides.length,
                physics: _slideCount > 1
                    ? const PageScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                onPageChanged: (page) => setState(() => _page = page),
                itemBuilder: (context, index) => slides[index],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.onTakeTest});

  final VoidCallback onTakeTest;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return AppSurface(
      key: const Key('personality-alert-card'),
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _IconBadge(
                icon: FontAwesomeIcons.circleExclamation,
                color: palette.warning,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Text(
                    'Complete your personality assessment',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            'Complete the personality assessment to unlock tailored '
            'recommendations and all restricted tools.',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const Spacer(),
          const SizedBox(height: 10),
          AppButton(
            key: const Key('feedback-take-test'),
            label: 'Take test',
            icon: FontAwesomeIcons.arrowRight,
            expand: true,
            onPressed: onTakeTest,
          ),
        ],
      ),
    );
  }
}

class _SurveyCard extends StatelessWidget {
  const _SurveyCard({
    required this.form,
    required this.dismissing,
    required this.onOpen,
    required this.onDismiss,
  });

  final FeedbackBanner form;
  final bool dismissing;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final text =
        form.bannerText.isNotEmpty ? form.bannerText : form.description;
    return AppSurface(
      key: Key('feedback-card-${form.id}'),
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _IconBadge(
                icon: FontAwesomeIcons.solidCommentDots,
                color: palette.warning,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    form.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 28,
                height: 28,
                child: AppIconButton(
                  key: Key('feedback-dismiss-x-${form.id}'),
                  icon: FontAwesomeIcons.xmark,
                  tooltip: 'Dismiss',
                  size: 28,
                  onPressed: dismissing ? null : onDismiss,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const Spacer(),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  key: Key('feedback-take-${form.id}'),
                  label: form.ctaLabel,
                  icon: FontAwesomeIcons.arrowRight,
                  expand: true,
                  onPressed: dismissing ? null : onOpen,
                ),
              ),
              const SizedBox(width: 4),
              AppButton(
                key: Key('feedback-dismiss-${form.id}'),
                label: 'Dismiss',
                variant: AppButtonVariant.ghost,
                size: AppButtonSize.small,
                loading: dismissing,
                onPressed: dismissing ? null : onDismiss,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon, required this.color});

  final FaIconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 36,
      height: 36,
      child: Center(
        child: FaIcon(icon, size: 24, color: color),
      ),
    );
  }
}
