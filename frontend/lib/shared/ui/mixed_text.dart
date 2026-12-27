/// An English line that quotes Arabic, in the order it was written.
///
/// Two quoted Arabic parts with nothing but a comma between them, as in
/// In “ٱلۡمُسۡتَقِيمَ”, “ق” sounded closer to “ك”, are laid out as one piece running
/// right to left, so the letter came before its word. Each quoted part is set
/// apart (U+2068, U+2069), and the quotes and commas stay with the English.
///
/// Only for showing: what the server sent is stored as it came.
String inWrittenOrder(String line) =>
    line.replaceAllMapped(_quotedArabic, (m) => '${m[1]}\u2068${m[2]}\u2069${m[3]}');

final _quotedArabic = RegExp('([“"])([^“”"\\nA-Za-z\u2068\u2069]*[\u0600-\u06FF][^“”"\\nA-Za-z\u2068\u2069]*)([”"])');
