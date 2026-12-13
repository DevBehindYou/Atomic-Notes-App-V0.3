import 'package:atomic_notes/utility/web_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only https pages open in the browser', () {
    expect(WebLinks.isWeb(WebLinks.support), isTrue);
    expect(WebLinks.isWeb(' https://example.com/page '), isTrue);
    expect(WebLinks.isWeb('http://example.com'), isFalse,
        reason: 'no plain http');
    expect(WebLinks.isWeb('/energypage'), isFalse, reason: 'in-app route');
    expect(WebLinks.isWeb('javascript:alert(1)'), isFalse);
    expect(WebLinks.isWeb('intent://scan/#Intent;scheme=zxing;end'), isFalse);
    expect(WebLinks.isWeb('https://'), isFalse, reason: 'no host');
    expect(WebLinks.isWeb(''), isFalse);
  });

  test('the support and developer pages are HTTPS links', () {
    expect(WebLinks.support,
        'https://atomic-notes-community.vercel.app/support-atomic-notes');
    expect(WebLinks.github, 'https://github.com/DevBehindYou');
    expect(WebLinks.developerWebsite, 'https://atomic-notes.devbehindyou.com');
    expect(WebLinks.isWeb(WebLinks.github), isTrue);
    expect(WebLinks.isWeb(WebLinks.developerWebsite), isTrue);
  });
}
