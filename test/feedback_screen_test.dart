import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/api/api_client.dart';
import 'package:enclavd/api/feedback_service.dart';
import 'package:enclavd/screens/feedback_screen.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/feedback_carousel.dart';

class _NoopStore implements SessionStore {
  @override
  Future<void> clear() async {}

  @override
  Future<List<SessionCookie>> load() async => const [];

  @override
  Future<void> save(List<SessionCookie> cookies) async {}
}

class _FakeFeedback extends FeedbackService {
  _FakeFeedback({this.detail})
      : super(
            ApiClient(store: _NoopStore(), apiBaseUrl: 'https://example.com'));

  FeedbackFormDetail? detail;
  Map<int, Object?>? submitted;

  @override
  Future<FeedbackFormDetail> fetchForm(int formId) async => detail!;

  @override
  Future<FeedbackSubmissionResult> submit(
    int formId,
    Map<int, Object?> answers,
  ) async {
    submitted = Map.of(answers);
    return FeedbackSubmissionResult(submissionId: 1, formId: formId);
  }
}

const _defaultQuestions = [
  FeedbackQuestion(
    id: 11,
    position: 1,
    prompt: 'Rate the feed',
    helpText: 'One to ten',
    type: 'rating',
    required: true,
    ratingMax: 10,
    lowLabel: 'Bad',
    highLabel: 'Great',
    options: [],
  ),
  FeedbackQuestion(
    id: 12,
    position: 2,
    prompt: 'Why are you here?',
    helpText: '',
    type: 'choice',
    required: true,
    ratingMax: 10,
    lowLabel: 'Not at all',
    highLabel: 'Extremely',
    options: ['Reading', 'Posting'],
  ),
  FeedbackQuestion(
    id: 13,
    position: 3,
    prompt: 'Anything else?',
    helpText: '',
    type: 'text',
    required: false,
    ratingMax: 10,
    lowLabel: 'Not at all',
    highLabel: 'Extremely',
    options: [],
  ),
];

FeedbackFormDetail _detail({
  bool available = true,
  bool alreadySubmitted = false,
  String? reason,
  List<FeedbackQuestion>? questions,
}) =>
    FeedbackFormDetail(
      id: 4,
      title: 'Feed pulse',
      description: 'Tell us how the feed feels.',
      ctaLabel: 'Take the pulse',
      available: available,
      reason: reason,
      alreadySubmitted: alreadySubmitted,
      questions: questions ?? _defaultQuestions,
    );

void main() {
  testWidgets('fills all three question types and submits', (tester) async {
    final fake = _FakeFeedback(detail: _detail());
    await tester.pumpWidget(MaterialApp(
      theme: buildEnclavdTheme(),
      home: FeedbackScreen(formId: 4, service: fake),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Feed pulse'), findsWidgets);

    await tester.tap(find.byKey(const Key('feedback-rating-11-9')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('feedback-choice-12-1')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('feedback-text-13')),
      'More long posts, please.',
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('feedback-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('feedback-submit')));
    await tester.pumpAndSettle();

    expect(fake.submitted?[11], 9);
    expect(fake.submitted?[12], 1);
    expect(fake.submitted?[13], 'More long posts, please.');
    expect(find.text('Thanks for your feedback'), findsOneWidget);
  });

  testWidgets('required answers block submission with an inline error',
      (tester) async {
    final fake = _FakeFeedback(detail: _detail());
    await tester.pumpWidget(MaterialApp(
      theme: buildEnclavdTheme(),
      home: FeedbackScreen(formId: 4, service: fake),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('feedback-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('feedback-submit')));
    await tester.pump();

    expect(fake.submitted, isNull);
    expect(find.text('Please answer every required question.'), findsOneWidget);
  });

  testWidgets('already submitted shows the thanks state', (tester) async {
    final fake = _FakeFeedback(
      detail: _detail(alreadySubmitted: true, questions: const []),
    );
    await tester.pumpWidget(MaterialApp(
      theme: buildEnclavdTheme(),
      home: FeedbackScreen(formId: 4, service: fake),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Thanks for your feedback'), findsOneWidget);
    expect(find.byKey(const Key('feedback-submit')), findsNothing);
  });

  testWidgets('unavailable survey shows a clear closed/unavailable state',
      (tester) async {
    final fake = _FakeFeedback(
      detail: _detail(
        available: false,
        reason: 'not_targeted',
        questions: const [],
      ),
    );
    await tester.pumpWidget(MaterialApp(
      theme: buildEnclavdTheme(),
      home: FeedbackScreen(formId: 4, service: fake),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Survey unavailable'), findsOneWidget);
    expect(find.text('Back to feed'), findsOneWidget);
  });

  testWidgets('carousel pages between the alert and survey cards',
      (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildEnclavdTheme(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: FeedbackCarousel(
            forms: const [
              FeedbackBanner(
                id: 4,
                title: 'Feed pulse',
                bannerText: 'How is the feed?',
                description: 'A quick check-in',
                ctaLabel: 'Take the pulse',
              ),
              FeedbackBanner(
                id: 5,
                title: 'Second survey',
                bannerText: 'Another one',
                description: '',
                ctaLabel: 'Take survey',
              ),
            ],
            showPersonalityAlert: true,
            onTakeTest: () {},
            onOpenForm: (_) {},
            onDismiss: (_) async => dismissed++,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('Complete your personality assessment'), findsOneWidget);

    await tester.tap(find.byKey(const Key('feedback-next')));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('Feed pulse'), findsWidgets);

    await tester.tap(find.byKey(const Key('feedback-dismiss-4')));
    await tester.pumpAndSettle();
    expect(dismissed, 1);
  });
}
