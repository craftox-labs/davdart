import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'ui/app.dart';

/// Lists the bundled Outfit typeface's licence on the in-app licence page.
void _registerFontLicence() {
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Outfit typeface'], text);
  });
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _registerFontLicence();
  // The app has its own right-click menus; keep the browser's from covering them.
  if (kIsWeb) BrowserContextMenu.disableContextMenu();
  runApp(DavdartApp());
}
