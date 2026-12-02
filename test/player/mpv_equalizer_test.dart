import 'package:flutter_test/flutter_test.dart';
import 'package:songies/player/eq_presets.dart';
import 'package:songies/player/equalizer.dart';

/// Models mpv: `af` is an option that every new file's audio chain is built
/// from; `af-command` only changes the current file's chain; setting a
/// property never throws.
class FakeMpv implements MpvCommands {
  final live = <Object>[];
  final af = <Object, String>{};
  final commands = <(Object, List<String>)>[];

  @override
  Iterable<Object> get players => live;

  void Function(Object player)? created;

  @override
  set onPlayerCreated(void Function(Object player)? f) => created = f;

  @override
  Future<void> setFilter(Object player, String filter) async =>
      af[player] = filter;

  @override
  Future<void> command(Object player, List<String> args) async =>
      commands.add((player, args));

  Future<void> newPlayer(Object p) async {
    live.add(p);
    created?.call(p);
    await pumpEventQueue();
  }
}

EqSettings on(EqPreset p) => EqSettings(on: true, gains: p.gains);

void main() {
  test('the filter: mpv converts the samples, ten named bands and a preamp, '
      'all equalizer stages (all that Windows has)', () {
    final f = mpvEqFilter(EqPreset.rock.gains);
    expect(f, startsWith('format=format=floatp,@songieseq:lavfi=['));
    expect(RegExp('equalizer@b').allMatches(f), hasLength(10));
    expect(f, contains('equalizer@b0=f=31:t=o:w=1:g=4.0'));
    expect(f, contains('equalizer@b4=f=500:t=o:w=1:g=-1.0'));
    expect(f, endsWith('equalizer@pre=f=1000:t=o:w=30:g=-2.0]'));
    final graph = RegExp(r'\[(.*)\]').firstMatch(f)!.group(1)!;
    expect(graph.split(',').map((s) => s.split('@').first).toSet(), {
      'equalizer',
    });
  });

  test(
    'settings applied while idle reach the next file; off is flat',
    () async {
      final mpv = FakeMpv();
      final eq = MpvEqualizerControl(mpv: mpv);
      await mpv.newPlayer('p');
      await eq.apply(on(EqPreset.rock));
      // The option the next file's chain is built from holds Rock.
      expect(mpv.af['p'], mpvEqFilter(EqPreset.rock.gains));
      await eq.apply(on(EqPreset.rock).copyWith(on: false));
      expect(mpv.af['p'], mpvEqFilter(kEqFlat));
    },
  );

  test('a player made later starts with the current gains', () async {
    final mpv = FakeMpv();
    final eq = MpvEqualizerControl(mpv: mpv);
    await eq.apply(on(EqPreset.vocal));
    await mpv.newPlayer('p2');
    expect(mpv.af['p2'], mpvEqFilter(EqPreset.vocal.gains));
  });

  test('a change mid-song is also sent to the playing chain', () async {
    final mpv = FakeMpv();
    final eq = MpvEqualizerControl(mpv: mpv);
    await mpv.newPlayer('p');
    mpv.commands.clear();
    await eq.apply(on(EqPreset.bassBoost));
    final sent = {for (final (_, a) in mpv.commands) a.last: a[3]};
    expect(sent['equalizer@b0'], '6.0');
    expect(sent['equalizer@pre'], '-3.0');
  });

  test('every platform has one; Windows sends no commands, its mpv does not '
      'take them', () async {
    final mpv = FakeMpv();
    final windows = equalizerFor(android: false, windows: true, mpv: () => mpv);
    expect(windows.available, isTrue);
    await mpv.newPlayer('p');
    await windows.apply(on(EqPreset.rock));
    expect(mpv.af['p'], mpvEqFilter(EqPreset.rock.gains));
    expect(mpv.commands, isEmpty);

    final linux = equalizerFor(android: false, windows: false, mpv: () => mpv);
    await linux.apply(on(EqPreset.rock));
    expect(mpv.commands, isNotEmpty);
  });
}
