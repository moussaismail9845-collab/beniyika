import 'dart:js_interop';
import 'dart:typed_data';

const supportsExcel = true;
@JS('downloadWashExcel')
external void _download(JSUint8Array bytes);

void downloadExcel(Uint8List data) => _download(data.toJS);
