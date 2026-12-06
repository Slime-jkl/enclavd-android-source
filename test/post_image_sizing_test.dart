import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/widgets/post_card.dart';

void main() {
  group('postImageDisplaySize', () {
    test('a portrait upload fills the card and caps at 65% of the viewport',
        () {
      final box = postImageDisplaySize(
        contentWidth: 576,
        naturalSize: const Size(1080, 1920),
        viewportHeight: 520,
      );

      expect(box.width, 576);
      expect(box.height, 338);
      expect(box.width, greaterThan(box.height),
          reason: 'cover-cropping turns the portrait into a card-width frame');
    });

    test('a wide upload fills the width without cropping', () {
      final box = postImageDisplaySize(
        contentWidth: 576,
        naturalSize: const Size(1920, 1080),
        viewportHeight: 520,
      );

      expect(box, const Size(576, 324));
    });

    test('upscales a small upload to the full column width', () {
      final box = postImageDisplaySize(
        contentWidth: 576,
        naturalSize: const Size(200, 100),
        viewportHeight: 800,
      );

      expect(box, const Size(576, 288));
    });

    test('an image that already fits keeps its natural ratio at full width',
        () {
      final box = postImageDisplaySize(
        contentWidth: 400,
        naturalSize: const Size(400, 500),
        viewportHeight: 1080,
      );

      expect(box, const Size(400, 500));
    });

    test('a wide upload on a tall window shows its full height', () {
      final box = postImageDisplaySize(
        contentWidth: 576,
        naturalSize: const Size(1920, 1080),
        viewportHeight: 900,
      );

      expect(box, const Size(576, 324));
    });

    test('a portrait upload on a tall window is still capped', () {
      final box = postImageDisplaySize(
        contentWidth: 576,
        naturalSize: const Size(1080, 1920),
        viewportHeight: 900,
      );

      expect(box, const Size(576, 585));
    });

    test('the detail view keeps the whole photo instead of cropping', () {
      final box = postImageDisplaySize(
        contentWidth: 576,
        naturalSize: const Size(1080, 1920),
        viewportHeight: 520,
        cropToWidth: false,
      );

      expect(box.height, 338);
      expect(box.width, closeTo(190.125, 0.01));
      expect(box.width / box.height, closeTo(1080 / 1920, 0.001),
          reason: 'the detail view must preserve the aspect ratio');
    });

    test('the probe placeholder holds a sane box', () {
      final box = postImageDisplaySize(
        contentWidth: 576,
        naturalSize: null,
        viewportHeight: 800,
      );

      expect(box, const Size(576, 180));
    });
  });
}
