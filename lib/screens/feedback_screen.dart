import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../api/feedback_service.dart';
import '../main.dart';
import '../services/analytics_service.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/shimmer.dart';
import '../widgets/ui/app_button.dart';
import '../widgets/ui/app_surface.dart';

enum _Phase { loading, error, form, thanks, unavailable }

/// One feedback survey. Reads the definition over the app API, collects
/// rating / choice / text answers, and stores one response per account.
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key, required this.formId, this.service});

  final int formId;
  final FeedbackService? service;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  FeedbackService? _service;
  _Phase _phase = _Phase.loading;
  String? _error;
  String? _reason;
  FeedbackFormDetail? _detail;
  final Map<int, Object?> _answers = {};
  final Map<int, TextEditingController> _textControllers = {};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    trackScreen('/feedback');
    _load();
  }

  @override
  void dispose() {
    for (final controller in _textControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    _service ??= widget.service ??
        (AppServices.current ?? await AppServices.create()).feedback;
    if (!mounted) return;
    setState(() {
      _phase = _Phase.loading;
      _error = null;
    });
    try {
      final detail = await _service!.fetchForm(widget.formId);
      if (!mounted) return;
      if (detail.alreadySubmitted) {
        setState(() {
          _detail = detail;
          _phase = _Phase.thanks;
        });
        return;
      }
      if (!detail.available) {
        setState(() {
          _detail = detail;
          _reason = detail.reason;
          _phase = _Phase.unavailable;
        });
        return;
      }
      for (final question in detail.questions) {
        if (question.isText) {
          _textControllers[question.id] = TextEditingController();
        }
      }
      setState(() {
        _detail = detail;
        _phase = _Phase.form;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = e.status == 401
            ? 'Session expired. Please log in again.'
            : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = 'Failed to load this survey.';
      });
    }
  }

  void _select(FeedbackQuestion question, Object value) {
    setState(() => _answers[question.id] = value);
  }

  String? _validate() {
    for (final question in _detail?.questions ?? const <FeedbackQuestion>[]) {
      if (!question.required) continue;
      if (question.isRating && !_answers.containsKey(question.id)) {
        return 'Please answer every required question.';
      }
      if (question.isChoice && !_answers.containsKey(question.id)) {
        return 'Please answer every required question.';
      }
      if (question.isText) {
        final text = _textControllers[question.id]?.text.trim() ?? '';
        if (text.isEmpty) return 'Please answer every required question.';
      }
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting || _detail == null) return;
    final validation = _validate();
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await _service!.submit(_detail!.id, _answers);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _phase = _Phase.thanks;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 409) {
        setState(() {
          _submitting = false;
          _phase = _Phase.thanks;
        });
        return;
      }
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'Could not save your feedback. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_detail?.title ?? 'Feedback'),
        backgroundColor: const Color(0xFF0B1628),
        centerTitle: true,
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [const Color(0xFF0B1628), context.enclavd.background],
          ),
        ),
        child: SafeArea(child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    switch (_phase) {
      case _Phase.loading:
        return ListView(
          padding: const EdgeInsets.all(16),
          children: const [
            ShimmerBox(width: 140, height: 14),
            SizedBox(height: 12),
            ShimmerBox(width: 220, height: 26),
            SizedBox(height: 14),
            ShimmerBox(width: double.infinity, height: 190),
            SizedBox(height: 12),
            ShimmerBox(width: double.infinity, height: 120),
          ],
        );
      case _Phase.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(
                  FontAwesomeIcons.cloudArrowDown,
                  size: 34,
                  color: context.enclavd.textSecondary,
                ),
                const SizedBox(height: 12),
                Text(
                  _error ?? 'Something went wrong.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.enclavd.textSecondary),
                ),
                const SizedBox(height: 16),
                AppButton(label: 'Try again', onPressed: _load),
              ],
            ),
          ),
        );
      case _Phase.thanks:
        return _ThanksView(
          onBack: () => Navigator.of(context).pop(true),
        );
      case _Phase.unavailable:
        return _UnavailableView(
          reason: _reason,
          onBack: () => Navigator.of(context).pop(),
        );
      case _Phase.form:
        return _buildForm();
    }
  }

  Widget _buildForm() {
    final questions = _detail?.questions ?? const <FeedbackQuestion>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 28),
      children: [
        AppSurface(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
          radius: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'FEEDBACK SURVEY',
                style: TextStyle(
                  color: context.enclavd.textSecondary,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _detail?.title ?? 'Feedback',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              if ((_detail?.description ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _detail!.description,
                  style: TextStyle(
                    color: context.enclavd.textSecondary,
                    fontSize: 13.5,
                    height: 1.45,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              if (_error != null) ...[
                _ErrorBanner(message: _error!),
                const SizedBox(height: 16),
              ],
              for (var i = 0; i < questions.length; i++) ...[
                if (i > 0) ...[
                  const SizedBox(height: 18),
                  const AppDivider(),
                  const SizedBox(height: 18),
                ],
                _QuestionBlock(
                  index: i + 1,
                  question: questions[i],
                  value: _answers[questions[i].id],
                  textController: _textControllers[questions[i].id],
                  onSelect: (value) => _select(questions[i], value),
                  onTextChanged: (value) {
                    final text = value.trim();
                    if (text.isEmpty) {
                      _answers.remove(questions[i].id);
                    } else {
                      _answers[questions[i].id] = value;
                    }
                  },
                ),
              ],
              const SizedBox(height: 24),
              AppButton(
                key: const Key('feedback-submit'),
                label: 'Submit feedback',
                icon: FontAwesomeIcons.paperPlane,
                expand: true,
                loading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _QuestionBlock extends StatelessWidget {
  const _QuestionBlock({
    required this.index,
    required this.question,
    required this.value,
    required this.textController,
    required this.onSelect,
    required this.onTextChanged,
  });

  final int index;
  final FeedbackQuestion question;
  final Object? value;
  final TextEditingController? textController;
  final ValueChanged<Object> onSelect;
  final ValueChanged<String> onTextChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$index.',
              style: TextStyle(
                color: context.enclavd.textSecondary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: question.prompt,
                  children: [
                    if (question.required)
                      TextSpan(
                        text: ' *',
                        style: TextStyle(color: context.enclavd.error),
                      ),
                  ],
                ),
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
        if (question.helpText.isNotEmpty) ...[
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: Text(
              question.helpText,
              style: TextStyle(
                color: context.enclavd.textSecondary,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (question.isRating) _buildRating(context),
        if (question.isChoice) _buildChoices(context),
        if (question.isText) _buildText(context),
      ],
    );
  }

  Widget _buildRating(BuildContext context) {
    final selected = value is int ? value as int : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 7.0;
        final width = (constraints.maxWidth - gap * 4) / 5;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var i = 1; i <= question.ratingMax; i++)
                  SizedBox(
                    width: width,
                    height: 40,
                    child: _RatingPill(
                      key: Key('feedback-rating-${question.id}-$i'),
                      value: i,
                      selected: selected == i,
                      onTap: () => onSelect(i),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: Text(
                    question.lowLabel,
                    style: TextStyle(
                      color: context.enclavd.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ),
                Text(
                  question.highLabel,
                  style: TextStyle(
                    color: context.enclavd.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildChoices(BuildContext context) {
    final selected = value is int ? value as int : null;
    return Column(
      children: [
        for (var i = 0; i < question.options.length; i++) ...[
          if (i > 0) const SizedBox(height: 7),
          _ChoiceRow(
            key: Key('feedback-choice-${question.id}-$i'),
            label: question.options[i],
            selected: selected == i,
            onTap: () => onSelect(i),
          ),
        ],
      ],
    );
  }

  Widget _buildText(BuildContext context) {
    return TextField(
      key: Key('feedback-text-${question.id}'),
      controller: textController,
      onChanged: onTextChanged,
      maxLines: 4,
      maxLength: 5000,
      textCapitalization: TextCapitalization.sentences,
      style: const TextStyle(fontSize: 14, height: 1.4),
      decoration: InputDecoration(
        hintText: 'Type your answer…',
        filled: true,
        fillColor: context.enclavd.cardSecondary.withValues(alpha: 0.55),
        contentPadding: const EdgeInsets.all(12),
        counterStyle: TextStyle(
          color: context.enclavd.textSecondary,
          fontSize: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.enclavd.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.enclavd.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.enclavd.link),
        ),
      ),
    );
  }
}

class _RatingPill extends StatelessWidget {
  const _RatingPill({
    super.key,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final int value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Semantics(
      button: true,
      selected: selected,
      label: '$value',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            color: selected
                ? palette.warning.withValues(alpha: 0.16)
                : palette.cardSecondary.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected ? palette.warning : palette.border,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Center(
            child: Text(
              '$value',
              style: TextStyle(
                color: selected ? palette.warning : palette.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected
              ? palette.link.withValues(alpha: 0.08)
              : palette.cardSecondary.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? palette.link : palette.border,
            width: selected ? 1.2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? palette.link : palette.textSecondary,
                  width: 1.4,
                ),
              ),
              child: selected
                  ? Center(
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: palette.link,
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 13.5, height: 1.3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.error.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FaIcon(
            FontAwesomeIcons.circleExclamation,
            size: 14,
            color: palette.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: palette.error,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThanksView extends StatelessWidget {
  const _ThanksView({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: AppSurface(
          padding: const EdgeInsets.all(24),
          radius: 14,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: context.enclavd.link.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: FaIcon(
                    FontAwesomeIcons.solidCircleCheck,
                    size: 28,
                    color: context.enclavd.link,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Thanks for your feedback',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                'Your response has been recorded. It helps us build a '
                'better community.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.enclavd.textSecondary,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              AppButton(
                label: 'Back to feed',
                expand: true,
                onPressed: onBack,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnavailableView extends StatelessWidget {
  const _UnavailableView({required this.reason, required this.onBack});

  final String? reason;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final notTargeted = reason == 'not_targeted';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: AppSurface(
          padding: const EdgeInsets.all(24),
          radius: 14,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FaIcon(
                FontAwesomeIcons.lock,
                size: 30,
                color: context.enclavd.textSecondary,
              ),
              const SizedBox(height: 14),
              Text(
                notTargeted ? 'Survey unavailable' : 'This survey is closed',
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                notTargeted
                    ? 'This survey is not available for your account.'
                    : 'It is no longer accepting responses.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.enclavd.textSecondary,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              AppButton(
                label: 'Back to feed',
                expand: true,
                onPressed: onBack,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
