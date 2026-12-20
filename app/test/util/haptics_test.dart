import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_credits/model/sound_cues.dart';
import 'package:poker_credits/util/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add('${call.arguments}');
      return null;
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

  test('all in is one heavy pulse', () async {
    await const Haptics().forCue(SoundCue.allIn);
    expect(calls, ['HapticFeedbackType.heavyImpact']);
  });

  test('winning a pot is two firm pulses, the game won is a rising run of three', () async {
    await const Haptics().forCue(SoundCue.win);
    expect(calls, ['HapticFeedbackType.mediumImpact', 'HapticFeedbackType.mediumImpact']);
    calls.clear();
    await const Haptics().forCue(SoundCue.gameWon);
    expect(calls, ['HapticFeedbackType.heavyImpact', 'HapticFeedbackType.mediumImpact', 'HapticFeedbackType.heavyImpact']);
  });

  test('being knocked out is one long heavy pulse and a level up is a tick', () async {
    await const Haptics().forCue(SoundCue.out);
    expect(calls, ['HapticFeedbackType.heavyImpact']);
    calls.clear();
    await const Haptics().forCue(SoundCue.levelUp);
    expect(calls, ['HapticFeedbackType.selectionClick']);
  });

  test('ordinary table sounds never buzz: chips, cards, joins and the rest stay silent', () async {
    const quiet = <SoundCue>{...SoundCue.values};
    const buzzing = <SoundCue>{SoundCue.allIn, SoundCue.win, SoundCue.gameWon, SoundCue.out, SoundCue.levelUp};
    for (final cue in quiet.difference(buzzing)) {
      await const Haptics().forCue(cue);
    }
    expect(calls, isEmpty);
  });

  test('vibration off, or the app in the background: nothing', () async {
    var on = false;
    await Haptics(enabled: () => on).forCue(SoundCue.allIn);
    expect(calls, isEmpty);
    on = true;
    await Haptics(enabled: () => on, foreground: () => false).forCue(SoundCue.allIn);
    expect(calls, isEmpty);
    await Haptics(enabled: () => on).forCue(SoundCue.allIn);
    expect(calls, hasLength(1));
  });
}
