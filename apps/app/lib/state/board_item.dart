export 'package:davdart/davdart.dart' show BoardItem, compareBoardItems;

/// Which kinds the Board shows (the Filter's Kind choices).
enum HomeKind {
  all('All items'),
  notes('Notes'),
  tasks('Tasks');

  const HomeKind(this.label);
  final String label;
}
