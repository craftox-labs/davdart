import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'calendar_view.dart';
import 'page_layout.dart';
import 'page_subtitle.dart';

/// The workspace Calendar page: the shared [CalendarView] (month grid and
/// the picked day's agenda, Day/Week/Month/Year) over every event and dated
/// task of the workspace, projects included. The view keeps its own picked
/// day and scale (a workspace switch starts it on today again, see the key
/// the app gives it).
class WorkspaceCalendarPage extends StatelessWidget {
  const WorkspaceCalendarPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final n = state.projectIndex.projects().length;
      return Column(
        key: const Key('ws-page-calendar'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: pagePadding(context).copyWith(bottom: 0),
            child: PageSubtitle(
              'Events and dated tasks across $n '
              '${n == 1 ? 'project' : 'projects'}',
            ),
          ),
          Expanded(
            child: CalendarView(state: state, whole: true, now: now),
          ),
        ],
      );
    },
  );
}
