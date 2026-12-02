import 'package:material_ui/material_ui.dart';
import 'package:paperless/app.dart';
import 'package:paperless/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Services.init();
  runApp(const PaperlessApp());
}
