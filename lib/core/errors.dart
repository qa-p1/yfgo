import 'dart:async';
import 'dart:io';

import 'bridge/api/stop.dart';
import 'log.dart';
import 'words/words.dart';

/// Something that did not work, in words a person can use. The only form in which an error reaches the screen.
class AppFailure implements Exception {
  const AppFailure(this.code, this.say, {this.fix, this.onFix});

  /// Stable, for tests and the log.
  final String code;

  /// One plain sentence.
  final String say;

  /// The word on the button that helps, and what it does.
  final String? fix;
  final void Function()? onFix;

  static AppFailure of(Object e) => switch (e) {
    AppFailure() => e,
    YfError(code: 'file') => AppFailure('file', w('This file cannot be opened.')),
    YfError(code: 'broken') => AppFailure('broken', w('This file is damaged or of a kind yfgo does not know.')),
    YfError(code: 'nothing') => AppFailure('nothing', w('There is nothing to work with here.')),
    YfError(code: 'full') => AppFailure('full', w('There is no more room on this device.')),
    YfError(code: 'stopped') => AppFailure('stopped', w('Stopped.')),
    TimeoutException() => AppFailure('slow', w('The answer took too long. Try again.')),
    FileSystemException(osError: OSError(errorCode: 28 || 112)) => AppFailure(
      'full',
      w('There is no more room on this device.'),
    ),
    FileSystemException() => AppFailure('file', w('This file or folder cannot be used.')),
    IOException() => AppFailure('net', w('No connection. What is saved still works.')),
    // An answer of another form than its service promised.
    TypeError() ||
    FormatException() ||
    RangeError() => _strange('nonsense', w('The answer cannot be read. Try again later.'), e),
    _ => _strange('other', w('That did not work. Try again.'), e),
  };

  static AppFailure _strange(String code, String say, Object e) {
    Log.warn('strange', e);
    return AppFailure(code, say);
  }

  bool get stopped => code == 'stopped';

  @override
  String toString() => 'AppFailure($code)';
}

/// "Only offline" is on, so nothing was asked.
class OnlyOffline extends AppFailure {
  OnlyOffline() : super('only-offline', w('"Only offline" is on, so yfgo did not ask the internet.'));
}

/// The person switched this off in "Who yfgo talked to", so nobody was asked.
class SwitchedOff extends AppFailure {
  SwitchedOff() : super('switched-off', w('You switched this off, so yfgo did not ask anybody.'));
}
