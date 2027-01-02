import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Pages about the app, from the docs folder of this repository.
final helpPage = Uri.parse('https://danopat.github.io/audiobooks-app/');
final privacyPage = helpPage.resolve('privacy.html');

/// Opens [page] in the phone's browser, or says so when there is none.
Future<void> openWebPage(BuildContext context, Uri page) async {
  final messenger = ScaffoldMessenger.of(context);
  var opened = false;
  try {
    opened = await launchUrl(page, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Told below.
  }
  if (!opened) {
    messenger.showSnackBar(
      SnackBar(content: Text("Couldn't open ${page.host}${page.path}")),
    );
  }
}
