/// A project's status as its tasks say it: the one derivation behind the
/// project Overview's Details and the workspace Portfolio.
enum ProjectStatus {
  noTasks('No tasks yet'),
  notStarted('Not started'),
  inProgress('In progress'),
  done('Done');

  const ProjectStatus(this.label);
  final String label;

  /// No tasks, none done, some done, or all done.
  static ProjectStatus of({required int total, required int finished}) =>
      total == 0
      ? noTasks
      : finished == total
      ? done
      : finished == 0
      ? notStarted
      : inProgress;
}
