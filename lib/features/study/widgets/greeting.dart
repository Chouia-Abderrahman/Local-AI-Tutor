import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';

/// "Good morning" and the like, for [now].
String timeGreeting(DateTime now) {
  final hour = now.hour;
  if (hour < 5) return 'Still up? Keep it short tonight';
  if (hour < 12) return 'Good morning';
  if (hour < 18) return 'Good afternoon';
  return 'Good evening';
}

/// Lines shown in place of the greeting, one per launch.
const studyMotivations = [
  'Small sessions add up',
  'One card at a time',
  'Consistency beats intensity',
  'Recall now, remember later',
  'Hard cards are where you learn',
  'Getting it wrong is how it sticks',
  'Forgetting is normal. Review fixes it',
  'Five cards is a fine start',
  'Review before you forget',
  'Progress, not perfection',
  'A little every day goes far',
  "Today's review, tomorrow's confidence",
  'You know more than last week',
  'Slow and steady fills the shelf',
  'Answer first, then check',
  'Future you will thank you',
  'Curious? Ask the chat',
  'Mistakes here are free',
  'Short and often beats long and rare',
  'Quiz yourself, not your notes',
];

/// A line for this launch from [lines], never [last] when there's a choice.
String pickGreeting(List<String> lines, String? last, Random random) {
  final options = [
    for (final line in lines)
      if (line != last) line,
  ];
  final from = options.isEmpty ? lines : options;
  return from[random.nextInt(from.length)];
}

/// The Study tab's headline for this opening of the app: the time-of-day
/// greeting or a motivational line, a different one from last time. A new
/// line is picked at launch and when the app comes back after
/// [_awayForNewLine] or more; never while it's in use.
final greetingProvider = FutureProvider<String>((ref) async {
  const key = 'greeting_last';
  DateTime? hiddenAt;
  final listener = AppLifecycleListener(
    onHide: () => hiddenAt = DateTime.now(),
    onShow: () {
      final away = hiddenAt == null
          ? Duration.zero
          : DateTime.now().difference(hiddenAt!);
      if (away >= _awayForNewLine) ref.invalidateSelf();
    },
  );
  ref.onDispose(listener.dispose);
  final db = ref.read(databaseProvider);
  final line = pickGreeting(
    [timeGreeting(DateTime.now()), ...studyMotivations],
    await db.getSetting(key),
    Random(),
  );
  await db.setSetting(key, line);
  return line;
});

const _awayForNewLine = Duration(minutes: 30);

/// The Study tab's headline, faded in once when the app opens.
class StudyGreeting extends ConsumerWidget {
  const StudyGreeting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final line = ref.watch(greetingProvider).value;
    final style = Theme.of(context).textTheme.displaySmall!;
    return AnimatedOpacity(
      opacity: line == null ? 0 : 1,
      duration: Duration(
        milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 400,
      ),
      child: Text(line ?? ' ', style: style),
    );
  }
}
