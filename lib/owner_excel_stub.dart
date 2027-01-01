import 'dart:typed_data';

const supportsExcel = false;
void downloadExcel(Uint8List data) =>
    throw UnsupportedError('Web download only');
