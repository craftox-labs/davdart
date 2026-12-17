import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'calendar_view.dart';

/// Home's Calendar tab: the shared [CalendarView] over the dated tasks and
/// cards of every workspace (mine only by default) and every workspace's
/// events, each in its workspace's colour (see [AppState.homeCalendarFeed]).
/// An item opens in its own workspace. Nothing is created from here: a new
/// item needs a workspace, and the calendar has no picker for one.
class HomeCalendarPage extends StatelessWidget {
  const HomeCalendarPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => Column(
      key: const Key('home-page-calendar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: CalendarView(
            state: state,
            feed: state.homeCalendarFeed,
            now: now,
          ),
        ),
      ],
    ),
  );
}
