import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/api/ranks_service.dart';

import 'api_client_test.dart' show Harness;

Map<String, dynamic> _payload({String rank = 'Member', int prestige = 120}) => {
      'success': true,
      'rank': {
        'rank': rank,
        'name': rank,
        'description': 'A member of the community.',
        'icon': 'user',
      },
      'prestige': prestige,
      'invited': 2,
      'account_age_months': 4,
      'account_age_label': '4 months',
      'is_active': true,
      'ladder': [
        {
          'rank': 'Newcomer',
          'name': 'Newcomer',
          'description': 'New.',
          'icon': 'seedling'
        },
        {
          'rank': 'Member',
          'name': 'Member',
          'description': 'Member.',
          'icon': 'user'
        },
        {
          'rank': 'Sage',
          'name': 'Sage',
          'description': 'Sage.',
          'icon': 'feather'
        },
      ],
      'progress': {
        'current': rank,
        'tier': 2,
        'next': 'Sage',
        'next_tier': 3,
        'requirements': [
          {
            'key': 'age',
            'label': 'Account older than 6 months',
            'met': false,
            'display': '4 / 6',
            'percent': 66,
          },
          {
            'key': 'prestige',
            'label': 'Prestige score 300',
            'met': false,
            'display': '$prestige / 300',
            'percent': 40,
          },
        ],
        'met_count': 0,
        'total': 2,
        'all_met': false,
        'completion_percent': 53,
      },
      'can_rank_up': false,
    };

void main() {
  group('RanksService.fetch', () {
    test('GETs /api/v1/ranks and parses ladder + progress', () async {
      final h = await Harness.start((req) async {
        if (req.uri.path == '/api/v1/ranks' && req.method == 'GET') {
          Harness.respond(req, body: jsonEncode(_payload()));
        } else {
          Harness.respond(req, status: 404);
        }
      });

      final status = await RanksService(h.client).fetch();
      expect(status.rank.rank, 'Member');
      expect(status.prestige, 120);
      expect(status.invited, 2);
      expect(status.accountAgeLabel, '4 months');
      expect(status.ladder.map((r) => r.rank), ['Newcomer', 'Member', 'Sage']);
      expect(status.progress!.next, 'Sage');
      expect(status.progress!.requirements, hasLength(2));
      expect(status.progress!.completionPercent, 53);
      expect(status.progress!.remaining, 2);
      expect(status.canRankUp, isFalse);
      expect(status.isTopOfLadder, isFalse);
      expect(status.isOutsideLadder, isFalse);
      await h.close();
    });

    test('parses staff accounts outside the ladder', () async {
      final h = await Harness.start((req) async {
        final body = _payload(rank: 'SysOp')
          ..['progress'] = null
          ..['can_rank_up'] = false;
        Harness.respond(req, body: jsonEncode(body));
      });

      final status = await RanksService(h.client).fetch();
      expect(status.isOutsideLadder, isTrue);
      expect(status.canRankUp, isFalse);
      await h.close();
    });
  });

  group('RanksService.rankUp', () {
    test('POSTs action=rank_up with CSRF and parses the new rank', () async {
      String? rawBody;
      String? csrf;
      final h = await Harness.start((req) async {
        if (req.uri.path.startsWith('/feed')) {
          Harness.respond(req,
              body: '<meta name="csrf-token" content="tok-r">');
        } else if (req.uri.path == '/api/v1/ranks') {
          rawBody = await utf8.decoder.bind(req).join();
          csrf = req.headers.value('x-csrf-token');
          final body = _payload(rank: 'Sage')
            ..['progress'] = null
            ..['can_rank_up'] = false;
          Harness.respond(req, body: jsonEncode(body));
        } else {
          Harness.respond(req, status: 404);
        }
      });

      final status = await RanksService(h.client).rankUp();
      expect(rawBody, jsonEncode({'action': 'rank_up'}));
      expect(csrf, 'tok-r');
      expect(status.rank.rank, 'Sage');
      await h.close();
    });
  });
}
