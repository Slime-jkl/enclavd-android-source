/// Builds the article body document rendered in the detail screen's WebView.
///
/// Same document as the site's article.php: the stored content is injected
/// as-is (the site decodes with htmlspecialchars_decode() and echoes it
/// raw) and the CSS is a mobile-adapted port of the site's
/// `.article-content` rules on the app's card background. "Continue Reading"
/// is rendered natively by the detail screen, not by this document.
/// Root-relative media and link URLs are rewritten against [baseUrl] so the
/// page survives hosts that ignore the base URL supplied with the initial
/// HTML.
String buildArticleHtml({
  required String contentHtml,
  required String baseUrl,
  String fontCss = '',
}) {
  final css = '''
    $fontCss
    /* Hidden until the bundled Montserrat faces are ready (see the reveal
       script at the bottom of the document). Without this the WebView paints
       a frame of fallback glyphs that then reflow once the font swaps in -
       the "glitchy text" flash seen when an article opens. visibility (not
       display) keeps the layout measurable while hidden. */
    html.fonts-loading body { visibility: hidden; }
    html { background: #030712; }
    body {
      margin: 0;
      padding: 14px 16px 24px;
      background: #030712;
      color: #d1d5db;
      font-family: 'Montserrat', system-ui, -apple-system, sans-serif;
      font-size: 15px;
      line-height: 1.65;
      -webkit-font-smoothing: antialiased;
    }
    .article-content h1 { font-size: 1.7em; font-weight: 700; margin: 1.3em 0 0.5em; color: #f9fafb; line-height: 1.25; }
    .article-content h2 { font-size: 1.45em; font-weight: 700; margin: 1.3em 0 0.5em; color: #f9fafb; line-height: 1.3; }
    .article-content h3 { font-size: 1.2em; font-weight: 600; margin: 1.3em 0 0.5em; color: #f9fafb; line-height: 1.4; }
    .article-content p { margin: 0 0 1.25em; }
    .article-content a { color: #60a5fa; text-decoration: underline; }
    .article-content ul { list-style-type: disc; padding-left: 1.5em; margin: 0 0 1.25em; }
    .article-content ol { list-style-type: decimal; padding-left: 1.5em; margin: 0 0 1.25em; }
    .article-content li { margin-bottom: 0.5em; }
    .article-content blockquote {
      border-left: 4px solid #4b5563; padding: 0.5em 1em; margin: 1.5em 0;
      background: rgba(31, 41, 55, 0.5); border-radius: 0 0.5rem 0.5rem 0;
      font-style: italic; color: #9ca3af;
    }
    .article-content img { max-width: 100%; height: auto; border-radius: 0.5rem; margin: 1.5em 0; display: block; }
    .article-content strong, .article-content b { font-weight: 700; color: #f3f4f6; }
    .article-content em, .article-content i { font-style: italic; }
    .article-content pre {
      background: #030712; padding: 1em; border-radius: 0.5rem;
      overflow-x: auto; margin: 0 0 1.25em; border: 1px solid #374151;
    }
    .article-content code {
      background: rgba(55, 65, 81, 0.5); padding: 0.2em 0.4em;
      border-radius: 0.25rem; font-family: monospace; font-size: 0.875em; color: #e5e7eb;
    }
    .article-content hr { border: none; border-top: 1px solid #374151; margin: 2em 0; }
    .article-content .ql-align-center { text-align: center; }
    .article-content .ql-align-right { text-align: right; }
    .article-content .ql-align-justify { text-align: justify; }
    .article-content .ql-align-center img { display: inline-block; margin-left: auto; margin-right: auto; }
  ''';

  // WebView2 (and some Android WebView builds) ignore the base URL passed
  // with initialData, which left every relative cover/content image blank.
  // Rewrite root-relative attributes up front so the document is self-
  // contained wherever it is hosted.
  final bodyHtml = _absolutize(contentHtml, baseUrl);

  return '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<script>
  // Mark the document hidden before the body parses, so not a single frame of
  // fallback-font text can paint. The reveal script below removes the class.
  document.documentElement.classList.add('fonts-loading');
</script>
<style>$css</style>
</head>
<body>
<div class="article-content">
$bodyHtml
</div>
<script>
  // Auto-height bridge: report the document height to the native WebView
  // host (EnclavdBridge channel) on load, on every image/font load (a
  // loaded asset changes the height after first paint) and on a few
  // delayed re-measures so the page settles to its final size.
  (function () {
    function report() {
      setTimeout(function () {
        try {
          EnclavdBridge.postMessage(String(document.documentElement.scrollHeight));
        } catch (e) {}
      }, 40);
    }
    function reveal() {
      if (document.documentElement.classList.contains('fonts-ready')) return;
      document.documentElement.classList.remove('fonts-loading');
      document.documentElement.classList.add('fonts-ready');
      try {
        // Height first: the host swaps its skeleton for the document as soon
        // as it sees 'ready', so it must already know the real height.
        EnclavdBridge.postMessage(String(document.documentElement.scrollHeight));
        EnclavdBridge.postMessage('ready');
      } catch (e) {}
      report();
    }
    // Wait for the inlined Montserrat faces before showing any text. The
    // timeout is a safety net so a font failure can never leave the body
    // permanently invisible.
    function revealWhenFontsReady() {
      if (document.fonts && document.fonts.ready) {
        document.fonts.ready.then(reveal, reveal);
        setTimeout(reveal, 1500);
      } else {
        reveal();
      }
    }
    document.addEventListener('load', report, true);
    window.addEventListener('resize', report);
    [250, 900, 2200].forEach(function (ms) { setTimeout(report, ms); });
    revealWhenFontsReady();
  })();
</script>
</body>
</html>
''';
}

/// Rewrites root-relative `src`/`href`/`poster` attributes to absolute URLs.
String _absolutize(String html, String baseUrl) {
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  return html.replaceAllMapped(
    RegExp('''(src|href|poster)=(["']?)/(?!/)'''),
    (m) => '${m[1]}=${m[2]}$base/',
  );
}
