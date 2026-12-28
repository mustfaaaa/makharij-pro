import 'package:flutter/material.dart';

import '../../../../shared/widgets/responsive_center.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_spacing.dart';
import 'contact_screen.dart' show supportEmail;

/// One heading of a legal page and the paragraphs under it.
class LegalSection {
  final String title;
  final List<String> paragraphs;
  const LegalSection(this.title, this.paragraphs);
}

/// The Terms of Service and the Privacy Policy, reachable before signing up
/// and from Settings.
///
/// The privacy text states what the code does today. Change it in the same
/// commit as anything that changes what is stored or where it is sent: the
/// session fields in backend/app/firestore_service.py, the assistant in
/// backend/app/rattil_assistant.py, or the Firestore writes in lib/.
class LegalScreen extends StatelessWidget {
  final String title;
  final String intro;
  final List<LegalSection> sections;

  const LegalScreen.terms({super.key})
      : title = 'Terms of Service',
        intro = 'These terms apply when you use MakharijPro AI. By creating an account you agree to them.',
        sections = termsSections;

  const LegalScreen.privacy({super.key})
      : title = 'Privacy Policy',
        intro = 'What MakharijPro AI keeps about you, where it is kept, and who can see it.',
        sections = privacySections;

  static const String updated = '16 December 2026';

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ResponsiveCenter(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenPadding, AppSpacing.md, AppSpacing.screenPadding, AppSpacing.xl),
          children: [
            Text(intro, style: textTheme.bodyLarge?.copyWith(height: 1.6)),
            const SizedBox(height: 4),
            Text('Last updated $updated', style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
            for (final section in sections) ...[
              const SizedBox(height: AppSpacing.lg),
              Semantics(header: true, child: Text(section.title, style: textTheme.headlineSmall)),
              for (final paragraph in section.paragraphs)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    paragraph,
                    style: textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary, height: 1.6),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

const termsSections = [
  LegalSection('What MakharijPro is', [
    'MakharijPro AI is a practice companion for reciting the Quran. It is a final year project of COMSATS University '
        'Islamabad, Abbottabad Campus, and is free to use for learning.',
  ]),
  LegalSection('What its feedback is worth', [
    'The feedback comes from a speech model and can be wrong, in both directions: it can mark a word you recited '
        'correctly, and it can miss a mistake.',
    'It does not replace a teacher, and it is not a certificate or an ijazah. Where it matters, ask a qualified '
        'teacher.',
  ]),
  LegalSection('Your account', [
    'Give an email address that is yours, and keep your password to yourself. You are responsible for what is done '
        'with your account.',
  ]),
  LegalSection('Using the app fairly', [
    'Record only yourself, or someone who has agreed to it.',
    'Do not try to break into the service, overload it, or reach another person\'s account.',
  ]),
  LegalSection('Other people\'s work', [
    'The recitations, fonts, photographs and speech model in the app belong to their owners. They are here for your '
        'personal, non-commercial practice; do not copy them out of the app to sell or publish.',
  ]),
  LegalSection('Availability', [
    'This is a student project. It can change, be unavailable for a time, or stop, and it comes without a guarantee.',
  ]),
  LegalSection('Questions', [
    'Write to us at $supportEmail.',
  ]),
];

const privacySections = [
  LegalSection('Your account', [
    'We keep your name, your email address and the date you joined. If you sign in with Google, the name and email '
        'come from your Google account.',
    'Sign-in is handled by Google Firebase Authentication. We never see your password.',
  ]),
  LegalSection('Your voice', [
    'The app records only after you tap the microphone. The recording goes to the MakharijPro server, which analyses '
        'it and returns the result. The server does not save the recording.',
  ]),
  LegalSection('Your practice', [
    'For each recitation we save the surah and ayahs, the date, the score, what the model heard for each word and how '
        'clear the recording was. If you tap "I said it right", that answer is saved with it.',
    'We also save your Qaida results, bookmarks, target surahs, hasanah count and the words you put right with the '
        'Ustad, so that they follow your account. Answers to the Mumtahin are not saved.',
    'We may use saved word results and your answers to measure and improve the feedback.',
  ]),
  LegalSection('Questions you ask Rattil', [
    'The app answers most requests itself. A question it cannot read is sent to Google Gemini, with the last few '
        'messages of that conversation and, when the question is about your practice, your scores and mistakes.',
    'Your name and email are not added to it. Google may use these messages to improve its products, so do not write '
        'anything private in them.',
  ]),
  LegalSection('Answers you report', [
    'If you report an answer of Rattil\'s, your question, that answer and the reason you chose are saved under your '
        'account, for the project team to read.',
  ]),
  LegalSection('Where it is kept, and who can see it', [
    'Your account and practice are stored in Google Firebase. Another user cannot open them. The project team can, to '
        'run the app and fix problems.',
    'It is kept until you delete your account.',
    'Settings such as theme, text size and your last read ayah stay on your device.',
    'The app has no advertising and no advertising or analytics trackers, and we do not sell your data.',
  ]),
  LegalSection('Deleting your data', [
    'In the app, open Settings and tap Delete account. Your account and everything saved in it are deleted at once, '
        'and cannot be brought back.',
    'If you no longer have the app, write to $supportEmail from the email address of your account, and ask us to '
        'delete it.',
  ]),
];
