import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// "Good morning" and the like, for [now].
String timeGreeting(DateTime now) {
  final hour = now.hour;
  if (hour < 5) return 'Still up? Keep it short tonight';
  if (hour < 12) return 'Good morning';
  if (hour < 18) return 'Good afternoon';
  return 'Good evening';
}

/// Lines shown after the greeting, a few at a time. Kept under about 40
/// characters so they fit two lines on a small phone.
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

/// The Study tab's headline: the time-of-day greeting, then a motivational
/// line every [interval], drawn without repeats until all have been shown.
class RotatingGreeting extends StatefulWidget {
  const RotatingGreeting({
    super.key,
    this.interval = const Duration(seconds: 9),
    this.lines = studyMotivations,
    this.random,
  });

  final Duration interval;
  final List<String> lines;
  final Random? random;

  @override
  State<RotatingGreeting> createState() => _RotatingGreetingState();
}

class _RotatingGreetingState extends State<RotatingGreeting> {
  late final Random _random = widget.random ?? Random();
  final _bag = <String>[];
  late String _text = timeGreeting(DateTime.now());
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.interval, (_) => _next());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _next() {
    if (_bag.isEmpty) {
      // A new round: every line once, plus the greeting, shuffled; never
      // the line just shown first.
      _bag
        ..addAll([...widget.lines, timeGreeting(DateTime.now())])
        ..shuffle(_random);
      if (_bag.length > 1 && _bag.last == _text) {
        _bag.insert(0, _bag.removeLast());
      }
    }
    if (mounted) setState(() => _text = _bag.removeLast());
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.displaySmall!;
    final still = MediaQuery.disableAnimationsOf(context);
    // Two lines tall whatever is shown, so nothing below jumps.
    final height =
        style.fontSize! *
        (style.height ?? 1.2) *
        2 *
        MediaQuery.textScalerOf(context).scale(1);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: AnimatedSwitcher(
        duration: Duration(milliseconds: still ? 0 : 520),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.bottomLeft,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.18),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: Text(
          _text,
          key: ValueKey(_text),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    );
  }
}
