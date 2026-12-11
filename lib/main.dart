import 'package:flutter/material.dart';

import 'app/app.dart';
import 'app/orientation.dart';
import 'app/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppOrientation.lockPortrait();
  runApp(NeteaseClientApp(services: await AppServices.create()));
}
