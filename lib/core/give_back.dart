import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';

import 'log.dart';
import 'speak.dart';

/// Lets the music of other apps be loud again. An iPhone keeps it quiet for as long as our sound has the device, and the player holds
/// on to that after a sentence is over: without this the music would stay quiet for the whole drive. [busy] says that something of
/// ours sounds again by then.
Future<void> giveSoundBack(bool Function() busy) async {
  if (!Platform.isIOS) return;
  // The player lets go a moment after it said that it is done, and until then the system refuses.
  for (final wait in const [150, 500, 1500]) {
    await Future<void>.delayed(Duration(milliseconds: wait));
    if (busy() || Speak.now.value != null) return;
    try {
      await AVAudioSession().setActive(false, avOptions: AVAudioSessionSetActiveOptions.notifyOthersOnDeactivation);
      return;
    } on Object catch (e) {
      Log.say('sound', 'not given back yet: ${e.runtimeType}');
    }
  }
}
