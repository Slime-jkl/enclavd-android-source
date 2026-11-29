import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/api/feedback_service.dart';

import 'api_client_test.dart' show Harness;

void main() {
  group('FeedbackService.fetchBanners', () {
    test('parses target list and the personality-test flag', () async {
      final h = await Harness.start((req) async {
        if (req.uri.path == '/api/v1/feedback' && req.method == 'GET') {
          Harness.respond(
            req,
            body: jsonEncode({
              'success': true,
              'personality_test_required': true,
              'forms': [
                {
                  'id': 4,
                  'title': 'Feed pulse',
                  'banner_text': 'How is the feed?',
                  'description': 'A quick check-in',
                  'cta_label': 'Take the pulse',
                  'closes_at': null,
                },
              ],
            }),
          );
        } else {
          Harness.respond(req, status: 404);
        }
      });

      final list = await FeedbackService(h.client).fetchBanners();
      expect(list.personalityTestRequired, isTrue);
      expect(list.forms, hasLength(1));
      expect(list.forms.single.id, 4);
      expect(list.forms.single.bannerText, 'How is the feed?');
      expect(list.forms.single.ctaLabel, 'Take the pulse');

      await h.close();
    });

    test('empty forms is valid', () async {
      final h = await Harness.start((req) async {
        Harness.respond(
          req,
          body: jsonEncode({
            'success': true,
            'personality_test_required': false,
            'forms': <Object>[],
          }),
        );
      });

      final list = await FeedbackService(h.client).fetchBanners();
      expect(list.personalityTestRequired, isFalse);
      expect(list.forms, isEmpty);
      await h.close();
    });
  });

  group('FeedbackService.fetchForm', () {
    test('parses questions and decodes type-specific fields', () async {
      String? query;
      final h = await Harness.start((req) async {
        if (req.uri.path == '/api/v1/feedback') {
          query = req.uri.queryParameters['id'];
          Harness.respond(
            req,
            body: jsonEncode({
              'success': true,
              'form': {
                'id': 4,
                'title': 'Feed pulse',
                'description': 'A quick check-in',
                'cta_label': 'Take the pulse',
                'status': 'published',
                'closes_at': null,
              },
              'available': true,
              'reason': null,
              'already_submitted': false,
              'questions': [
                {
                  'id': 11,
                  'position': 1,
                  'prompt': 'Rate the feed',
                  'help_text': 'One to ten',
                  'type': 'rating',
                  'required': true,
                  'rating_max': 10,
                  'low_label': 'Bad',
                  'high_label': 'Great',
                },
                {
                  'id': 12,
                  'position': 2,
                  'prompt': 'Why are you here?',
                  'help_text': '',
                  'type': 'choice',
                  'required': true,
                  'options': ['Reading', 'Posting'],
                },
                {
                  'id': 13,
                  'position': 3,
                  'prompt': 'Anything else?',
                  'help_text': '',
                  'type': 'text',
                  'required': false,
                },
              ],
            }),
          );
        } else {
          Harness.respond(req, status: 404);
        }
      });

      final detail = await FeedbackService(h.client).fetchForm(4);
      expect(query, '4');
      expect(detail.title, 'Feed pulse');
      expect(detail.available, isTrue);
      expect(detail.questions, hasLength(3));
      expect(detail.questions[0].isRating, isTrue);
      expect(detail.questions[0].ratingMax, 10);
      expect(detail.questions[1].options, ['Reading', 'Posting']);
      expect(detail.questions[2].isText, isTrue);

      await h.close();
    });
  });

  group('FeedbackService.submit', () {
    test('POSTs JSON + CSRF answers and parses the id', () async {
      Map<String, dynamic>? body;
      String? csrf;
      final h = await Harness.start((req) async {
        if (req.uri.path.startsWith('/feed')) {
          Harness.respond(
            req,
            body: '<meta name="csrf-token" content="tok-feedback">',
          );
        } else if (req.uri.path == '/api/v1/feedback' && req.method == 'POST') {
          body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          csrf = req.headers.value('x-csrf-token');
          Harness.respond(
            req,
            body: jsonEncode({
              'success': true,
              'submission_id': 91,
              'form_id': 4,
            }),
          );
        } else {
          Harness.respond(req, status: 404);
        }
      });

      final result = await FeedbackService(h.client).submit(4, {
        11: 9,
        12: 1,
        13: 'More long posts, please.',
      });
      expect(csrf, 'tok-feedback');
      expect(body?['form_id'], 4);
      final answers = body?['answers'] as Map<String, dynamic>;
      expect(answers['11'], 9);
      expect(answers['12'], 1);
      expect(answers['13'], 'More long posts, please.');
      expect(result.submissionId, 91);
      expect(result.formId, 4);

      await h.close();
    });

    test('409 surfaces as ApiException', () async {
      final h = await Harness.start((req) async {
        if (req.uri.path.startsWith('/feed')) {
          Harness.respond(req, body: '<meta name="csrf-token" content="t">');
        } else {
          Harness.respond(
            req,
            status: 409,
            body: '{"error":"You have already submitted this survey."}',
          );
        }
      });

      await expectLater(
        FeedbackService(h.client).submit(4, {11: 9}),
        throwsA(isA<Exception>()),
      );
      await h.close();
    });
  });

  test('dismiss POSTs the form id', () async {
    Map<String, dynamic>? body;
    final h = await Harness.start((req) async {
      if (req.uri.path.startsWith('/feed')) {
        Harness.respond(req, body: '<meta name="csrf-token" content="t">');
      } else if (req.uri.path == '/api/v1/feedback_dismiss') {
        body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
        Harness.respond(req, body: '{"success":true,"form_id":4}');
      } else {
        Harness.respond(req, status: 404);
      }
    });

    await FeedbackService(h.client).dismiss(4);
    expect(body?['form_id'], 4);
    await h.close();
  });
}
