import 'package:davdart/src/note.dart';
import 'package:davdart/src/plan_item.dart';
import 'package:test/test.dart';

const body = 'item_id: davdart-x\n'
    "status: backlog (proposed; tm's go moves it to todo)\n"
    'owner: tm (decides)\n'
    'github_ref: (none)\n'
    'custom_key: keep\n'
    '\n'
    'First paragraph.\n\n'
    '## Heading\nline: not a header';

void main() {
  test('reads header fields and free text', () {
    final p = PlanItem.fromNote(
      Note(uid: 'u', summary: 'T', description: body, categories: ['davdart']),
    );
    expect(p.itemId, 'davdart-x');
    expect(p.status, 'backlog');
    expect(p.owner, 'tm (decides)');
    expect(p.githubRef, '(none)');
    expect(p.fields.keys.last, 'custom_key');
    expect(p.text, startsWith('First paragraph.'));
    expect(p.text, contains('line: not a header'));
  });

  test('due reads a header date, ignores bad ones', () {
    PlanItem p(String v) => PlanItem.fromNote(
          Note(uid: 'u', description: 'status: todo\ndue: $v\n\nx'),
        );
    expect(p('2026-12-31 (soft)').due, DateTime.utc(2026, 12, 31));
    expect(p('2026-02-30').due, isNull);
    expect(p('soon').due, isNull);
  });

  test('toDescription round-trips unchanged', () {
    final p = PlanItem.fromNote(Note(uid: 'u', description: body));
    expect(p.toDescription(), body);
  });

  test('setStatus updates the field and the status tag', () {
    final n = Note(
      uid: 'u',
      description: body,
      categories: ['davdart', 'status-backlog'],
    );
    final p = PlanItem.fromNote(n)..setStatus('todo');
    p.apply();
    expect(PlanItem.fromNote(n).status, 'todo');
    expect(n.categories, ['davdart', 'status-todo']);
    expect(n.description, contains('status: todo\n'));
  });

  test('a note without a header has no fields and keeps its text', () {
    const plain = '# Heading\n\nSome text: with a colon.';
    final p = PlanItem.fromNote(Note(uid: 'u', description: plain));
    expect(p.fields, isEmpty);
    expect(p.toDescription(), plain);
  });

  test('a header run that does not end at a blank line is not a header', () {
    const odd = 'status: x\nthen prose follows directly';
    final p = PlanItem.fromNote(Note(uid: 'u', description: odd));
    expect(p.fields, isEmpty);
    expect(p.text, odd);
  });

  test('falls back to the status-* tag when there is no status field', () {
    final p = PlanItem.fromNote(
      Note(uid: 'u', description: 'owner: tm', categories: ['status-done']),
    );
    expect(p.status, 'done');
  });

  test('clearStatus removes the status line and tags, keeps the rest', () {
    final p = PlanItem.fromNote(
      Note(
        uid: 'u',
        description: body,
        categories: ['davdart', 'status-backlog'],
      ),
    );
    p.clearStatus();
    expect(p.status, isNull);
    expect(p.note.categories, ['davdart']);
    expect(p.toDescription(), isNot(contains('status:')));
    expect(p.toDescription(), contains('custom_key: keep'));
  });

  test('setPriority keeps extra text after the value', () {
    final n = Note(uid: 'u', description: 'priority: high  # because x\n\nt');
    PlanItem.fromNote(n)
      ..setPriority('low')
      ..apply();
    expect(n.description, 'priority: low  # because x\n\nt');
    final m = Note(uid: 'u', description: 'priority: high (urgent)\n\nt');
    PlanItem.fromNote(m)
      ..setPriority('medium')
      ..apply();
    expect(m.description, 'priority: medium (urgent)\n\nt');
  });

  test('setPriority on a value with no word replaces the whole value', () {
    // Current behaviour: `(x)` starts with a character the "keep the extra
    // text" pattern stops at, so nothing is kept and the old value is
    // dropped, not appended to.
    final n = Note(uid: 'u', description: 'priority: (x)\n\nt');
    final p = PlanItem.fromNote(n);
    expect(p.priorityWord, isNull);
    expect(p.priority, isNull);
    p
      ..setPriority('low')
      ..apply();
    expect(n.description, 'priority: low\n\nt');
  });

  group('checkHeaderKeys', () {
    test('accepts the standard keys and plain bodies', () {
      checkHeaderKeys('item_id: a\nstatus: todo\nowner: tm\n\ntext');
      checkHeaderKeys('Just a sentence.\n\nmore');
      checkHeaderKeys('word: text\nno blank line after');
    });

    test('rejects other keys and names them', () {
      expect(
        () => checkHeaderKeys('status: todo\ndesigner: uii\nphase: 2\n\nx'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('designer, phase'), contains('tags')),
          ),
        ),
      );
    });

    test('keys the item already has stay allowed', () {
      checkHeaderKeys('designer: uii\n\nx', allow: {'designer'});
    });
  });
}
