class StudyStreak {
  final int currentDays;
  final int longestDays;
  final int totalStudyDays;
  final int todayCardsReviewed;
  final int todayFocusMinutes;
  final int weeklyCardsReviewed;
  final int weeklyFocusMinutes;
  final int totalCardsReviewed;
  final int totalFocusMinutes;

  const StudyStreak({
    required this.currentDays,
    required this.longestDays,
    required this.totalStudyDays,
    this.todayCardsReviewed = 0,
    this.todayFocusMinutes = 0,
    this.weeklyCardsReviewed = 0,
    this.weeklyFocusMinutes = 0,
    this.totalCardsReviewed = 0,
    this.totalFocusMinutes = 0,
  });

  factory StudyStreak.fromDayKeys(Iterable<String> keys, {DateTime? now}) =>
      _fromTotals(keys.toSet(), const <String, Map<String, int>>{}, now);

  factory StudyStreak.fromDailyActivities(
    Iterable<Map<String, Object?>> records, {
    DateTime? now,
  }) {
    final Map<String, Map<String, int>> byDay = <String, Map<String, int>>{};
    for (final Map<String, Object?> record in records) {
      final Object? rawDay = record['dayKey'];
      if (rawDay is! String ||
          rawDay.length != 8 ||
          DateTime.tryParse(
                '${rawDay.substring(0, 4)}-${rawDay.substring(4, 6)}-${rawDay.substring(6, 8)}',
              ) ==
              null) {
        continue;
      }
      final int cards = (record['cardsReviewed'] as num?)?.toInt() ?? 0;
      final int minutes = (record['focusMinutes'] as num?)?.toInt() ?? 0;
      if (cards <= 0 && minutes <= 0) continue;
      byDay[rawDay] = <String, int>{
        'cardsReviewed': cards,
        'focusMinutes': minutes,
      };
    }
    return _fromTotals(byDay.keys.toSet(), byDay, now);
  }

  static StudyStreak _fromTotals(
    Set<String> days,
    Map<String, Map<String, int>> totals,
    DateTime? now,
  ) {
    final DateTime currentDate = now ?? DateTime.now();
    String key(DateTime date) =>
        '${date.year.toString().padLeft(4, '0')}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}';

    int current = 0;
    DateTime cursor = DateTime.utc(
      currentDate.year,
      currentDate.month,
      currentDate.day,
    );
    if (!days.contains(key(cursor))) {
      cursor = cursor.subtract(const Duration(days: 1));
    }
    while (days.contains(key(cursor))) {
      current++;
      cursor = cursor.subtract(const Duration(days: 1));
    }

    final List<DateTime> sorted =
        days
            .map(
              (String value) => DateTime.tryParse(
                '${value.substring(0, 4)}-${value.substring(4, 6)}-${value.substring(6, 8)}T00:00:00Z',
              ),
            )
            .whereType<DateTime>()
            .toList()
          ..sort();
    int longest = 0;
    int run = 0;
    DateTime? previous;
    for (final DateTime date in sorted) {
      run = previous != null && date.difference(previous).inDays == 1
          ? run + 1
          : 1;
      if (run > longest) longest = run;
      previous = date;
    }

    final int totalCards = totals.values.fold<int>(
      0,
      (int sum, Map<String, int> day) => sum + (day['cardsReviewed'] ?? 0),
    );
    final int totalMinutes = totals.values.fold<int>(
      0,
      (int sum, Map<String, int> day) => sum + (day['focusMinutes'] ?? 0),
    );
    final DateTime today = DateTime(
      currentDate.year,
      currentDate.month,
      currentDate.day,
    );
    final String todayKey = key(today);
    final int todayCards = totals[todayKey]?['cardsReviewed'] ?? 0;
    final int todayMinutes = totals[todayKey]?['focusMinutes'] ?? 0;
    final DateTime monday = today.subtract(Duration(days: today.weekday - 1));
    int weeklyCards = 0;
    int weeklyMinutes = 0;
    for (final MapEntry<String, Map<String, int>> entry in totals.entries) {
      final DateTime? date = DateTime.tryParse(
        '${entry.key.substring(0, 4)}-${entry.key.substring(4, 6)}-${entry.key.substring(6, 8)}',
      );
      if (date == null || date.isBefore(monday) || date.isAfter(today)) {
        continue;
      }
      weeklyCards += entry.value['cardsReviewed'] ?? 0;
      weeklyMinutes += entry.value['focusMinutes'] ?? 0;
    }

    return StudyStreak(
      currentDays: current,
      longestDays: longest,
      totalStudyDays: days.length,
      todayCardsReviewed: todayCards,
      todayFocusMinutes: todayMinutes,
      weeklyCardsReviewed: weeklyCards,
      weeklyFocusMinutes: weeklyMinutes,
      totalCardsReviewed: totalCards,
      totalFocusMinutes: totalMinutes,
    );
  }

  List<StudyAchievement> achievements() => <StudyAchievement>[
    StudyAchievement(
      title: 'First study day',
      detail: 'Complete your first study session.',
      unlocked: totalStudyDays >= 1,
    ),
    StudyAchievement(
      title: '100 cards',
      detail: 'Review 100 flashcards.',
      unlocked: totalCardsReviewed >= 100,
    ),
    StudyAchievement(
      title: 'Focus builder',
      detail: 'Complete five hours of focus time.',
      unlocked: totalFocusMinutes >= 300,
    ),
    StudyAchievement(
      title: 'Week streak',
      detail: 'Study seven days in a row.',
      unlocked: longestDays >= 7,
    ),
    StudyAchievement(
      title: 'Month streak',
      detail: 'Study thirty days in a row.',
      unlocked: longestDays >= 30,
    ),
  ];
}

class StudyAchievement {
  final String title;
  final String detail;
  final bool unlocked;

  const StudyAchievement({
    required this.title,
    required this.detail,
    required this.unlocked,
  });
}
