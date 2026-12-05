import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/utils/article_html.dart';

void main() {
  test('injects the content as-is and keeps the measurement bridge', () {
    final html = buildArticleHtml(
      contentHtml: '<p>Hello &amp; <strong>world</strong></p>',
      baseUrl: 'https://enclavd.com',
    );

    expect(html, contains('<p>Hello &amp; <strong>world</strong></p>'),
        reason: 'the stored HTML body is injected verbatim');
    expect(html, contains('fonts-loading'),
        reason: 'the body is hidden until the bundled font is ready');
    expect(html, contains('document.fonts.ready'),
        reason: 'the reveal waits for the Montserrat faces');
    expect(html, contains("postMessage('ready')"),
        reason: 'the host is told when the body is ready to be shown');
    expect(html, contains('EnclavdBridge'),
        reason: 'the auto-height measurement script ships with every doc');
  });

  test('injects the provided self-hosted font CSS', () {
    final html = buildArticleHtml(
      contentHtml: '<p>x</p>',
      baseUrl: 'https://enclavd.com',
      fontCss:
          "@font-face{font-family:'Montserrat';src:url(data:font/woff2;base64,AAAA) format('woff2');}",
    );
    expect(html, contains('data:font/woff2;base64,AAAA'),
        reason: 'web_font.dart inlines the faces as data URIs');
  });

  test('never appends Continue Reading - the app renders it natively', () {
    final html = buildArticleHtml(
      contentHtml: '<p>Only one article.</p>',
      baseUrl: 'https://enclavd.com',
    );
    expect(html, contains('Only one article.'));
    expect(html, isNot(contains('Continue Reading')));
    expect(html, isNot(contains('<div class="related">')));
  });

  test('root-relative media and links resolve against the base URL', () {
    // WebView2 ignores the base URL that comes with initialData, which left
    // every relative image blank on Windows - so the document is rewritten.
    final html = buildArticleHtml(
      contentHtml: '<p><img src="/public/articles/a.jpg"></p>'
          '<p><a href="/article/other">next</a></p>'
          '<p><img src="https://cdn.example.com/b.jpg"></p>'
          '<p><img src="//cdn.example.com/c.jpg"></p>',
      baseUrl: 'https://enclavd.com/',
    );

    expect(html, contains('src="https://enclavd.com/public/articles/a.jpg"'));
    expect(html, contains('href="https://enclavd.com/article/other"'));
    expect(html, contains('src="https://cdn.example.com/b.jpg"'),
        reason: 'absolute URLs are left alone');
    expect(html, contains('src="//cdn.example.com/c.jpg"'),
        reason: 'protocol-relative URLs are left alone');
  });
}
