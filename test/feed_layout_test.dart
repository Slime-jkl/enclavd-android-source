import 'package:enclavd/screens/feed_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('feedColumnLayoutFor', () {
    test('caps the feed on very wide windows and grows the rails', () {
      const width = 1920.0;
      final layout = feedColumnLayoutFor(width);

      expect(layout.feedWidth, 560);
      expect(layout.railWidth, 652);
      expect(layout.hasLeftRail, isTrue);
      expect(layout.hasRightRail, isTrue);
      expect(layout.gap, 16);
      expect(layout.pagePadding, 12);
      expect(
        layout.feedWidth +
            layout.railWidth * 2 +
            layout.gap * 2 +
            layout.pagePadding * 2,
        closeTo(width, 0.001),
      );
    });

    test('keeps the gutters fixed while the rails absorb extra width', () {
      for (final width in <double>[820, 900, 1055, 1056, 1200, 1440, 1920]) {
        final layout = feedColumnLayoutFor(width);
        final railCount =
            (layout.hasLeftRail ? 1 : 0) + (layout.hasRightRail ? 1 : 0);
        final used = layout.feedWidth +
            layout.railWidth * railCount +
            layout.gap * railCount +
            layout.pagePadding * 2;

        expect(used, closeTo(width, 0.001), reason: 'at $width');
        expect(layout.feedWidth, lessThanOrEqualTo(560),
            reason: 'feed cap at $width');
      }
    });

    test('adds the right rail at 820 and the left rail at 1056', () {
      final oneColumn = feedColumnLayoutFor(819);
      expect(oneColumn.hasLeftRail, isFalse);
      expect(oneColumn.hasRightRail, isFalse);
      expect(oneColumn.feedWidth, 560);

      final twoColumns = feedColumnLayoutFor(820);
      expect(twoColumns.hasLeftRail, isFalse);
      expect(twoColumns.hasRightRail, isTrue);
      expect(twoColumns.feedWidth, 560);
      expect(twoColumns.railWidth, 220);

      final almostThree = feedColumnLayoutFor(1055);
      expect(almostThree.hasLeftRail, isFalse);
      expect(almostThree.hasRightRail, isTrue);
      expect(almostThree.railWidth, 455);

      final threeColumns = feedColumnLayoutFor(1056);
      expect(threeColumns.hasLeftRail, isTrue);
      expect(threeColumns.hasRightRail, isTrue);
      expect(threeColumns.feedWidth, 560);
      expect(threeColumns.railWidth, 220);
    });

    test('centres a capped feed on tablets and fills narrow phones', () {
      final tablet = feedColumnLayoutFor(768);
      expect(tablet.feedWidth, 560);
      expect(tablet.hasLeftRail, isFalse);
      expect(tablet.hasRightRail, isFalse);

      final phone = feedColumnLayoutFor(400);
      expect(phone.feedWidth, 400);
      expect(phone.railWidth, 0);
      expect(phone.hasLeftRail, isFalse);
      expect(phone.hasRightRail, isFalse);
    });

    test('never exceeds the post-card cap across common window sizes', () {
      for (double width = 320; width <= 2560; width += 40) {
        final layout = feedColumnLayoutFor(width);
        expect(layout.feedWidth, lessThanOrEqualTo(560), reason: 'at $width');
        expect(layout.feedWidth, greaterThan(0), reason: 'at $width');
        expect(layout.railWidth, greaterThanOrEqualTo(0), reason: 'at $width');
      }
    });
  });
}
