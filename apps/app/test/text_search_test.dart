import 'package:davdart_app/state/text_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the shared matcher reads the title, the body and the location', () {
    expect(matchesSearch('kick', title: 'Kickoff'), isTrue);
    expect(matchesSearch('KICK', title: 'Kickoff'), isTrue);
    expect(matchesSearch(' agen', title: 'x', description: 'Agenda'), isTrue);
    expect(matchesSearch('room 4', title: 'x', location: 'Room 4'), isTrue);
    expect(matchesSearch('nothing', title: 'x', description: 'y'), isFalse);
  });

  test('an empty query keeps everything', () {
    expect(matchesSearch('', title: 'x'), isTrue);
    expect(
      matchesSearch('   ', title: '', description: '', location: ''),
      isTrue,
    );
  });
}
