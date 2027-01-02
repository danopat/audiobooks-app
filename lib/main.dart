import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/settings.dart';
import 'data/transfers.dart';
import 'phone/phone_bridge.dart';
import 'phone/pocket_guard.dart';
import 'phone/home_widget.dart';
import 'player/audio_engine.dart';
import 'player/shake.dart';
import 'ui/root.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final model = AppModel(
    engine: await JustAudioEngine.start(),
    settings: Settings(await SharedPreferences.getInstance()),
    vault: SecureVault(),
    transfers: BackgroundTransfers(),
    dir: await getApplicationSupportDirectory(),
    shakes: phoneShakes,
  );
  await model.start();
  final widget = PhoneWidgetBoard();
  try {
    await widget.start();
  } on PlatformException {
    // The app works without its widget.
  }
  HomeWidgetUpdater(model, widget).start();
  if (Platform.isIOS) PhoneBridge(model).start();
  PocketGuard(model).start();
  // Now a button on the lock screen or widget can start the last book.
  model.engine.remote.markReady();
  runApp(AudiobooksApp(model: model));
}
