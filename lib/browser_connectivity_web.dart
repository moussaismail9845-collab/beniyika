import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool get browserIsOnline => web.window.navigator.onLine;

Stream<bool> get browserOnlineChanges => Stream<bool>.multi((controller) {
  final onlineListener = ((web.Event _) => controller.add(true)).toJS;
  final offlineListener = ((web.Event _) => controller.add(false)).toJS;
  web.window.addEventListener('online', onlineListener);
  web.window.addEventListener('offline', offlineListener);
  controller.add(browserIsOnline);
  controller.onCancel = () {
    web.window.removeEventListener('online', onlineListener);
    web.window.removeEventListener('offline', offlineListener);
  };
});
