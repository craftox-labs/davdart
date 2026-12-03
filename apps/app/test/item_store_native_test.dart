import 'dart:io';

import 'package:davdart_app/data/item_store_native.dart';
import 'package:davdart_app/data/sqlite_item_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// A platform that answers with [path], instead of the real app support
/// directory of the machine running the tests.
class _SupportDirectory extends PathProviderPlatform {
  _SupportDirectory(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late PathProviderPlatform original;

  setUp(() async {
    original = PathProviderPlatform.instance;
    dir = await Directory.systemTemp.createTemp('davdart_');
  });
  tearDown(() async {
    PathProviderPlatform.instance = original;
    await dir.delete(recursive: true);
  });

  test(
    'the native store keeps one file in the app support directory',
    () async {
      PathProviderPlatform.instance = _SupportDirectory('${dir.path}/support');

      final store = defaultItemStore();
      expect(store, isA<SqliteItemStore>());
      expect(store.isDurable, isTrue);
      await store.write('davdart.space.v1/item/n1', 'A');

      expect(
        File('${dir.path}/support/records.sqlite3').existsSync(),
        isTrue,
        reason: 'one database file, in the directory the platform names',
      );

      // The next session builds its store the same way and reads the record.
      final again = defaultItemStore();
      expect(await again.read('davdart.space.v1/item/n1'), 'A');
      (again as SqliteItemStore).close();
    },
  );
}
