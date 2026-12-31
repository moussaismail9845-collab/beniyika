import 'dart:js_interop';

@JS('isPwaInstalled')
external JSBoolean _isPwaInstalled();

@JS('triggerPwaInstall')
external JSPromise<JSString> _triggerPwaInstall();

@JS('watchPwaInstalled')
external JSFunction _watchPwaInstalled(JSFunction callback);

bool isPwaInstalled() {
  try {
    return _isPwaInstalled().toDart;
  } catch (_) {
    return false;
  }
}

Future<String> requestPwaInstall() async {
  try {
    return (await _triggerPwaInstall().toDart).toDart;
  } catch (_) {
    return 'unavailable';
  }
}

void Function() watchPwaInstalled(void Function() callback) {
  try {
    final unsubscribe = _watchPwaInstalled(callback.toJS);
    return () {
      unsubscribe.callAsFunction();
    };
  } catch (_) {
    return () {};
  }
}
