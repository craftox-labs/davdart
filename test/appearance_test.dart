import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

Note _folder({List<String>? extra}) => Note(
      uid: 'f1',
      summary: 'Site',
      categories: [folderTag],
      extraLines: extra,
    );

void main() {
  test('colour and icon are raw X- lines on the folder note', () {
    final n = _folder();
    expect(n.color, isNull);
    expect(n.icon, isNull);
    n.color = 'teal';
    n.icon = 'rocket';
    expect(n.extraLines, ['X-DAVDART-COLOR:teal', 'X-DAVDART-ICON:rocket']);
    n.color = 'pink';
    expect(n.extraLines.where((l) => l.startsWith('X-DAVDART-COLOR')), [
      'X-DAVDART-COLOR:pink',
    ]);
    n.icon = null;
    expect(n.icon, isNull);
    expect(n.extraLines, ['X-DAVDART-COLOR:pink']);
    n.color = '  ';
    expect(n.extraLines, isEmpty);
  });

  test('they survive an iCalendar round trip with other lines kept', () {
    final n = _folder(extra: ['ATTACH:http://x/a.png']);
    n.color = 'amber';
    n.icon = 'globe';
    final back = parseNotes(serializeNote(n)).single;
    expect(back.color, 'amber');
    expect(back.icon, 'globe');
    expect(back.extraLines, contains('ATTACH:http://x/a.png'));
    expect(back.categories, contains(folderTag));
  });

  test('a sync merge keeps a colour set on one side', () {
    final base = _folder();
    final local = base.copyWith()..color = 'green';
    final remote = base.copyWith(summary: 'Site 2');
    final merged = mergeNotes(base, local, remote).note;
    expect(merged.color, 'green');
    expect(merged.summary, 'Site 2');
  });

  test('a colour changed on the other side is taken over', () {
    final base = _folder()..color = 'blue';
    final local = base.copyWith();
    final remote = base.copyWith()..color = 'purple';
    expect(mergeNotes(base, local, remote).note.color, 'purple');
  });

  test('changing a line keeps its position among other lines', () {
    final n = _folder(extra: [
      'X-DAVDART-COLOR:blue',
      'X-DAVDART-ASSIGNEE:ann',
      'X-DAVDART-ICON:code',
      'X-DAVDART-RANK:2.0',
    ]);
    n.color = 'pink';
    n.icon = 'code'; // unchanged value
    expect(n.extraLines, [
      'X-DAVDART-COLOR:pink',
      'X-DAVDART-ASSIGNEE:ann',
      'X-DAVDART-ICON:code',
      'X-DAVDART-RANK:2.0',
    ]);
    n.icon = null;
    expect(n.extraLines, [
      'X-DAVDART-COLOR:pink',
      'X-DAVDART-ASSIGNEE:ann',
      'X-DAVDART-RANK:2.0',
    ]);
  });
}
