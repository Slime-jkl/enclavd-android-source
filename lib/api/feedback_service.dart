import 'api_client.dart';

/// One banner card the feed carousel can show. The API only returns forms
/// the viewer is targeted for and has not dismissed or answered.
class FeedbackBanner {
  const FeedbackBanner({
    required this.id,
    required this.title,
    required this.bannerText,
    required this.description,
    required this.ctaLabel,
    this.closesAt,
  });

  final int id;
  final String title;
  final String bannerText;
  final String description;
  final String ctaLabel;
  final String? closesAt;

  factory FeedbackBanner.fromJson(Map<String, dynamic> json) => FeedbackBanner(
        id: (json['id'] as num?)?.toInt() ?? 0,
        title: json['title'] as String? ?? '',
        bannerText: json['banner_text'] as String? ?? '',
        description: json['description'] as String? ?? '',
        ctaLabel: json['cta_label'] as String? ?? 'Take survey',
        closesAt: json['closes_at'] as String?,
      );
}

class FeedbackBannerList {
  const FeedbackBannerList({
    required this.personalityTestRequired,
    required this.forms,
  });

  final bool personalityTestRequired;
  final List<FeedbackBanner> forms;
}

/// A rating, multiple-choice, or free-text question. [ratingMax] and
/// [options] are only meaningful for their respective types.
class FeedbackQuestion {
  const FeedbackQuestion({
    required this.id,
    required this.position,
    required this.prompt,
    required this.helpText,
    required this.type,
    required this.required,
    required this.ratingMax,
    required this.lowLabel,
    required this.highLabel,
    required this.options,
  });

  final int id;
  final int position;
  final String prompt;
  final String helpText;
  final String type;
  final bool required;
  final int ratingMax;
  final String lowLabel;
  final String highLabel;
  final List<String> options;

  bool get isRating => type == 'rating';
  bool get isChoice => type == 'choice';
  bool get isText => type == 'text';

  factory FeedbackQuestion.fromJson(Map<String, dynamic> json) {
    final rawOptions = json['options'];
    return FeedbackQuestion(
      id: (json['id'] as num?)?.toInt() ?? 0,
      position: (json['position'] as num?)?.toInt() ?? 0,
      prompt: json['prompt'] as String? ?? '',
      helpText: json['help_text'] as String? ?? '',
      type: json['type'] as String? ?? 'text',
      required: json['required'] as bool? ?? false,
      ratingMax:
          ((json['rating_max'] as num?)?.toInt() ?? 10).clamp(2, 10).toInt(),
      lowLabel: json['low_label'] as String? ?? 'Not at all',
      highLabel: json['high_label'] as String? ?? 'Extremely',
      options: rawOptions is List
          ? rawOptions.whereType<String>().toList(growable: false)
          : const [],
    );
  }
}

class FeedbackFormDetail {
  const FeedbackFormDetail({
    required this.id,
    required this.title,
    required this.description,
    required this.ctaLabel,
    required this.available,
    required this.reason,
    required this.alreadySubmitted,
    required this.questions,
  });

  final int id;
  final String title;
  final String description;
  final String ctaLabel;
  final bool available;
  final String? reason;
  final bool alreadySubmitted;
  final List<FeedbackQuestion> questions;

  factory FeedbackFormDetail.fromJson(Map<String, dynamic> json) {
    final form = json['form'] as Map<String, dynamic>? ?? const {};
    final rawQuestions = json['questions'];
    return FeedbackFormDetail(
      id: (form['id'] as num?)?.toInt() ?? 0,
      title: form['title'] as String? ?? 'Feedback',
      description: form['description'] as String? ?? '',
      ctaLabel: form['cta_label'] as String? ?? 'Take survey',
      available: json['available'] as bool? ?? false,
      reason: json['reason'] as String?,
      alreadySubmitted: json['already_submitted'] as bool? ?? false,
      questions: rawQuestions is List
          ? [
              for (final q in rawQuestions)
                if (q is Map<String, dynamic>) FeedbackQuestion.fromJson(q),
            ]
          : const [],
    );
  }
}

class FeedbackSubmissionResult {
  const FeedbackSubmissionResult({
    required this.submissionId,
    required this.formId,
  });

  final int submissionId;
  final int formId;
}

/// The user-facing feedback API: feed banners, one survey, answers, and
/// permanent dismissal. There is deliberately no admin surface here.
class FeedbackService {
  FeedbackService(this._api);

  final ApiClient _api;

  /// Published forms targeted at the viewer, minus dismissed/submitted
  /// ones, plus whether the personality-test alert should lead the carousel.
  Future<FeedbackBannerList> fetchBanners() async {
    final json = await _api.getJson('/api/v1/feedback');
    final raw = json['forms'];
    return FeedbackBannerList(
      personalityTestRequired:
          json['personality_test_required'] as bool? ?? false,
      forms: raw is List
          ? [
              for (final f in raw)
                if (f is Map<String, dynamic>) FeedbackBanner.fromJson(f),
            ]
          : const [],
    );
  }

  Future<FeedbackFormDetail> fetchForm(int formId) async {
    final json = await _api.getJson(
      '/api/v1/feedback',
      query: {'id': '$formId'},
    );
    return FeedbackFormDetail.fromJson(json);
  }

  /// Answers keyed by question id. Rating and choice values are ints;
  /// free text is a String.
  Future<FeedbackSubmissionResult> submit(
    int formId,
    Map<int, Object?> answers,
  ) async {
    final json = await _api.postJson('/api/v1/feedback', {
      'form_id': formId,
      'answers': {
        for (final entry in answers.entries) '${entry.key}': entry.value,
      },
    });
    return FeedbackSubmissionResult(
      submissionId: (json['submission_id'] as num?)?.toInt() ?? 0,
      formId: (json['form_id'] as num?)?.toInt() ?? formId,
    );
  }

  /// A dismissal is permanent for this account. Repeated calls are safe.
  Future<void> dismiss(int formId) async {
    await _api.postJson('/api/v1/feedback_dismiss', {'form_id': formId});
  }
}
