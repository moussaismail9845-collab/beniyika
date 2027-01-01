import 'dart:js_interop';
import 'dart:typed_data';

@JS('readWashPlate')
external JSPromise<JSString> _read(JSUint8Array bytes);

const cameraPlateSupported = true;

Future<String> readPlateBytes(Uint8List bytes) async =>
    (await _read(bytes.toJS).toDart).toDart;
