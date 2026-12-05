import 'package:davdart_app/state/project_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('status follows done over total tasks', () {
    ProjectStatus of(int total, int done) =>
        ProjectStatus.of(total: total, finished: done);
    expect(of(0, 0), ProjectStatus.noTasks);
    expect(of(3, 0), ProjectStatus.notStarted);
    expect(of(3, 1), ProjectStatus.inProgress);
    expect(of(3, 3), ProjectStatus.done);
    expect(ProjectStatus.inProgress.label, 'In progress');
    expect(ProjectStatus.noTasks.label, 'No tasks yet');
  });
}
