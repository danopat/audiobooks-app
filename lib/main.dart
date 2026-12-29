import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/settings.dart';
import 'data/transfers.dart';
import 'player/audio_engine.dart';
import 'ui/root.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final model = AppModel(
    engine: await JustAudioEngine.start(),
    settings: Settings(await SharedPreferences.getInstance()),
    vault: SecureVault(),
    transfers: BackgroundTransfers(),
    dir: await getApplicationSupportDirectory(),
  );
  await model.start();
  runApp(AudiobooksApp(model: model));
}
