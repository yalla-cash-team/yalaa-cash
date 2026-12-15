import 'package:flutter/services.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

const _channel = MethodChannel('yallacash/files');

/// Saves an exported report on the device and returns where it went, or
/// null when it could not be saved. Replaceable in tests.
Future<String?> Function(DownloadedFile file) merchantFileSaver = _saveToDownloads;

Future<String?> _saveToDownloads(DownloadedFile file) async {
  try {
    return await _channel.invokeMethod<String>('saveToDownloads', {
      'bytes': file.bytes,
      'fileName': file.fileName,
      'mimeType': file.contentType,
    });
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
