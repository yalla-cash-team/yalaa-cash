import 'dart:typed_data';

import 'package:yalla_cash_admin/src/download/file_saver_stub.dart'
    if (dart.library.js_interop) 'package:yalla_cash_admin/src/download/file_saver_web.dart' as impl;

/// Saves downloaded bytes as a file. On the web the browser downloads it;
/// elsewhere it returns false. Replaceable in tests.
Future<bool> Function(Uint8List bytes, String fileName, String contentType)
    adminFileSaver = impl.saveBytes;
