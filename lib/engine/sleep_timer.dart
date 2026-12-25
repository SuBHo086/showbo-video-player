import 'dart:async';

import 'package:flutter/foundation.dart';

/// Pauses whatever is playing after a while, or when the current video or song ends. One for the whole app.
class SleepTimer extends ChangeNotifier {
  Timer? _timer;
  DateTime? _at;
  bool _atEnd = false;

  /// When it will pause; null when off or waiting for the end.
  DateTime? get at => _at;
  bool get atEnd => _atEnd;
  bool get on => _at != null || _atEnd;

  void start(Duration after, VoidCallback pause) {
    cancel();
    _at = DateTime.now().add(after);
    _timer = Timer(after, () {
      cancel();
      pause();
    });
    notifyListeners();
  }

  void startAtEnd() {
    cancel();
    _atEnd = true;
    notifyListeners();
  }

  /// Called when a video or song ends: true, once, if this was the one to stop after.
  bool takeEnd() {
    if (!_atEnd) return false;
    cancel();
    return true;
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _at = null;
    _atEnd = false;
    notifyListeners();
  }
}

final sleepTimer = SleepTimer();
