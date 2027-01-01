import 'owner_offline_queue.dart' show plateKey;
export 'plate_reader_stub.dart'
    if (dart.library.js_interop) 'plate_reader_web.dart';

// Only suggest conventional Turkish private plates. Special plates stay manual.
String? cameraPlateCandidate(String raw) {
  final key = plateKey(raw).replaceFirst(RegExp(r'^TR(?=[0-9])'), '');
  final match = RegExp(r'^([0-9]{2})([A-Z]{1,3})([0-9]{2,5})$').firstMatch(key);
  if (match == null) return null;
  final province = int.parse(match[1]!);
  if (province < 1 || province > 81 || key.length < 7 || key.length > 8) {
    return null;
  }
  return '${match[1]} ${match[2]} ${match[3]}';
}
