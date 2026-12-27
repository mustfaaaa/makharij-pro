class ProgressSummary {
  final int totalSessions;
  final int currentStreak;
  final double overallAccuracy;

  /// Session counts per day for the last 10 weeks, shaped [week][day],
  /// capped 0-4 to match the dashboard's 5-level color scale.
  final List<List<int>> activityHeatmap;

  /// Rolling correct-rate (0-100) per Tajweed rule, keyed by display label
  /// (e.g. "Ghunnah (nasalization)"), for the rules the server checks. Empty
  /// while there are no recitations.
  final Map<String, double> ruleMastery;

  /// How often each surah was recited, by number, over the whole history. One
  /// recitation can run through several.
  final Map<int, int> surahs;

  const ProgressSummary({
    required this.totalSessions,
    required this.currentStreak,
    required this.overallAccuracy,
    this.activityHeatmap = const [],
    this.ruleMastery = const {},
    this.surahs = const {},
  });
}
