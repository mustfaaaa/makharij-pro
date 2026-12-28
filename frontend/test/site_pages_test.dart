// The web pages in site/ say word for word what the app's own Terms and Privacy
// pages say, and give the same address. Google Play is given links to them.
//
// After changing either text or the address, write them again with
//   flutter test --dart-define=WRITE_SITE=true test/site_pages_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/settings/presentation/screens/contact_screen.dart' show supportEmail;
import 'package:frontend/features/settings/presentation/screens/legal_screen.dart';

const _lastUpdated = '28 December 2026';

String _text(String text) => const HtmlEscape(HtmlEscapeMode.element)
    .convert(text)
    .replaceAll(supportEmail, '<a href="mailto:$supportEmail">$supportEmail</a>');

String _page(String title, String description, String body) => '''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<meta name="description" content="$description">
<link rel="icon" href="icon.png">
<link rel="stylesheet" href="style.css">
</head>
<body>
<header class="bar"><a href="index.html"><img src="icon.png" alt="" width="44" height="44">MakharijPro AI</a></header>
<main>
$body
</main>
<footer>
<a href="privacy.html">Privacy Policy</a>
<a href="terms.html">Terms of Service</a>
<a href="delete-account.html">Delete your account</a>
</footer>
</body>
</html>
''';

String _legal(String title, List<LegalSection> sections) => _page('$title | MakharijPro AI', '$title of the MakharijPro AI app.', [
      '<h1>$title</h1>',
      '<p class="date">MakharijPro AI. Last updated $_lastUpdated.</p>',
      for (final section in sections) ...[
        '<h2>${_text(section.title)}</h2>',
        for (final paragraph in section.paragraphs) '<p>${_text(paragraph)}</p>',
      ],
    ].join('\n'));

final _pages = {
  'index.html': _page('MakharijPro AI', 'An app that listens to your Quran recitation and helps you with Tajweed.', '''
<h1>Recite the Quran, and hear what to work on</h1>
<p>MakharijPro AI is an Android app that listens as you recite, follows you word by word, and shows where your Tajweed needs care. It also teaches the Noorani Qaida, letter by letter.</p>
<p>The app is free and has no advertising. It is a final year project of COMSATS University Islamabad, Abbottabad Campus.</p>
<p>Its feedback comes from a speech model and can be wrong. It does not replace a teacher.</p>
<h2>Contact</h2>
<p>Write to us at ${_text(supportEmail)}.</p>'''),
  'privacy.html': _legal('Privacy Policy', privacySections),
  'terms.html': _legal('Terms of Service', termsSections),
  'delete-account.html': _page('Delete your account | MakharijPro AI', 'How to delete your MakharijPro AI account and its data.', '''
<h1>Delete your MakharijPro AI account</h1>
<h2>In the app</h2>
<ol>
<li>Open MakharijPro AI and go to Settings.</li>
<li>Under Account, tap Delete account.</li>
<li>Tap Delete to confirm.</li>
</ol>
<p>Your account is deleted at once.</p>
<h2>Without the app</h2>
<p>Write to <a href="mailto:$supportEmail?subject=Delete%20my%20MakharijPro%20AI%20account">$supportEmail</a> from the email address of your account, and ask us to delete it. We delete it within 30 days and reply when it is done.</p>
<h2>What is deleted</h2>
<ul>
<li>Your name, email address and sign-in</li>
<li>Your recitations: scores, word results and your answers about them</li>
<li>Your Qaida results, bookmarks, target surahs and hasanah count</li>
<li>The words you put right with the Ustad, and the answers of Rattil's you reported</li>
</ul>
<p>Voice recordings are never saved, so there are none to delete.</p>
<p>This cannot be undone. The server keeps a technical log of requests, which does not say who made them.</p>'''),
};

void main() {
  for (final MapEntry(key: name, value: page) in _pages.entries) {
    test('site/$name is up to date', () {
      final file = File('../site/$name');
      if (const bool.fromEnvironment('WRITE_SITE')) file.writeAsStringSync(page);
      expect(file.readAsStringSync().replaceAll('\r\n', '\n'), page);
    });
  }
}
