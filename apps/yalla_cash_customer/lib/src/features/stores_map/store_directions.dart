import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// Opens a link outside the app; false when nothing can handle it.
typedef ExternalLauncher = Future<bool> Function(Uri uri, LaunchMode mode);

Future<bool> launchExternally(Uri uri, LaunchMode mode) =>
    launchUrl(uri, mode: mode);

/// Opens the route to [coordinates] in a maps app, trying in order:
///
/// 1. an installed app that handles Google Maps links (opens the route);
/// 2. any other maps app (Android `geo:` link, or Apple Maps on iOS);
/// 3. the same route in the browser.
///
/// The phone's own maps app finds the starting point, so Yalla Cash never
/// needs, asks for or sees the customer's location. Returns false when
/// nothing could be opened.
Future<bool> openStoreDirections(
  StoreCoordinates coordinates,
  String storeName, {
  ExternalLauncher launch = launchExternally,
}) async {
  final point = '${coordinates.latitude},${coordinates.longitude}';
  final route = Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': point,
  });
  final other = defaultTargetPlatform == TargetPlatform.iOS
      ? Uri.https('maps.apple.com', '/', {'daddr': point})
      : Uri.parse('geo:$point?q=$point(${Uri.encodeComponent(storeName)})');
  for (final (uri, mode) in [
    (route, LaunchMode.externalNonBrowserApplication),
    (other, LaunchMode.externalApplication),
    (route, LaunchMode.externalApplication),
  ]) {
    try {
      if (await launch(uri, mode)) return true;
    } on Object {
      // No app for this link: try the next one.
    }
  }
  return false;
}
