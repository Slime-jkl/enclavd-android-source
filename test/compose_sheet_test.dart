import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:enclavd/api/feed_service.dart';
import 'package:enclavd/screens/compose_screen.dart';
import 'package:enclavd/services/compose_draft.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/ui/app_button.dart';
import 'package:enclavd/widgets/ui/app_sheet.dart';

/// A real 1x1 PNG: the picked bytes have to decode for the bake to run.
final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

XFile _file(String name) => XFile.fromData(
      Uint8List.fromList(_pngBytes),
      name: name,
      mimeType: 'image/png',
    );

class _MemoryDraftStore extends ComposeDraftStore {
  _MemoryDraftStore([this.draft]);

  ComposeDraft? draft;
  int saves = 0;
  int clears = 0;

  @override
  Future<ComposeDraft?> load() async => draft;

  @override
  Future<void> save(ComposeDraft value) async {
    saves++;
    draft = value;
  }

  @override
  Future<void> clear() async {
    clears++;
    draft = null;
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  group('compose sheet', () {
    testWidgets('opens as the standard bottom sheet', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => ComposeScreen.open(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(AppSheet), findsOneWidget);
      expect(find.text('Create post'), findsOneWidget,
          reason: 'the sheet supplies the title instead of an app bar');
    });

    testWidgets('edit mode names the sheet for editing', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => ComposeScreen.open(
                  context,
                  post: Post.fromJson(const {
                    'id': 1,
                    'content': 'hello',
                    'created_at': '2026-01-01 00:00:00',
                    'username': 'dev',
                    'rank': 'Member',
                  }),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Edit post'), findsOneWidget);
    });

    testWidgets('the add-image button greys out and stays still while baking',
        (tester) async {
      final bake = Completer<Uint8List>();
      await tester.pumpWidget(MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(
          body: ComposeScreen(
            pickImages: () async => [_file('a.png'), _file('b.png')],
            bake: (_) => bake.future,
          ),
        ),
      ));

      await tester.tap(find.widgetWithText(AppButton, 'Add Image'));
      // The picks are in and held mid-preparation by the completer.
      await tester.pump();
      await tester.pump();

      final addMore = find.widgetWithText(AppButton, 'Add More');
      expect(addMore, findsOneWidget);
      final button = tester.widget<AppButton>(addMore);
      expect(button.onPressed, isNull,
          reason: 'the control must not accept a second pick while baking');
      expect(button.loading, isFalse,
          reason: 'the button itself must not spin - only the preview does');
      expect(button.icon, FontAwesomeIcons.image,
          reason: 'the icon stays put, nothing swaps for a spinner');
      expect(
        find.descendant(
          of: addMore,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      bake.complete(_pngBytes);
      await _settle(tester);

      final after = tester.widget<AppButton>(addMore);
      expect(after.onPressed, isNotNull,
          reason: 'the button comes back once every pick is prepared');
    });

    testWidgets('restores an abandoned draft with its text and image',
        (tester) async {
      final store = _MemoryDraftStore(ComposeDraft(
        text: 'Unfinished thought',
        images: [Uint8List.fromList(_pngBytes)],
        imagePaths: const ['/tmp/draft-image.jpg'],
      ));
      await tester.pumpWidget(MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(body: ComposeScreen(drafts: store)),
      ));
      await tester.pump();
      await tester.pump();

      expect(find.text('Unfinished thought'), findsOneWidget);
      expect(find.byKey(const ValueKey('ready')), findsOneWidget);
    });

    testWidgets('typing then closing writes the draft to storage',
        (tester) async {
      final store = _MemoryDraftStore();
      await tester.pumpWidget(MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(body: ComposeScreen(drafts: store)),
      ));
      await tester.pump();
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'half a post');
      await tester.pump(const Duration(milliseconds: 700));

      expect(store.draft?.text, 'half a post');

      // Leaving the screen saves one final time rather than clearing it.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
      expect(store.clears, 0);
      expect(store.draft?.text, 'half a post');
    });
  });
}
