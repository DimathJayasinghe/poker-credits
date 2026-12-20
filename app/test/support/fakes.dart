import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:poker_credits/model/app_settings.dart';
import 'package:poker_credits/model/hosting.dart';
import 'package:poker_credits/net/socket_client.dart';
import 'package:poker_credits/net/transport.dart';
import 'package:poker_credits/platform/host_finder.dart';
import 'package:poker_credits/platform/host_keep_alive.dart';
import 'package:poker_credits/platform/external_links.dart';
import 'package:poker_credits/platform/host_server.dart';
import 'package:poker_credits/platform/settings_store.dart';
import 'package:poker_credits/platform/token_store.dart';
import 'package:poker_credits/platform/wake_lock.dart';
import 'package:poker_credits/provider/services.dart';
import 'package:poker_credits/provider/settings_provider.dart';
import 'package:poker_credits/util/haptics.dart';
import 'package:poker_credits/model/sound_cues.dart';
import 'package:poker_credits/platform/sound_player.dart';
import 'package:poker_credits/util/sound.dart';
import 'package:poker_protocol/poker_protocol.dart';
import 'package:refena_flutter/refena_flutter.dart';

import 'test_app.dart';

/// A scripted socket for tests.
class FakeTransport implements Transport {
  final _incoming = StreamController<String>();
  final List<ClientMessage> sent = <ClientMessage>[];
  bool closed = false;

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  void send(String frame) => sent.add(decodeClient(frame).body);

  /// The server sends [message].
  void serverSends(ServerMessage message) => _incoming.add(encodeServer(message));

  /// The socket drops.
  void drop() => unawaited(_incoming.close());

  @override
  Future<void> close() async {
    closed = true;
    if (!_incoming.isClosed) await _incoming.close();
  }
}

/// Hands out [FakeTransport]s and records every connect.
class FakeNetwork {
  final List<FakeTransport> opened = <FakeTransport>[];

  /// Every address a connection was attempted to, including refused ones.
  final List<Uri> uris = <Uri>[];
  bool refuseConnections = false;

  FakeTransport get last => opened.last;

  Future<Transport> connect(Uri uri) async {
    uris.add(uri);
    if (refuseConnections) throw StateError('connection refused');
    final transport = FakeTransport();
    opened.add(transport);
    return transport;
  }
}

/// Loads the bundled fonts so widget text has real glyph metrics.
Future<void> loadFonts() => loadBrutalFonts();

RoomView roomView({
  int hand = 1,
  int? activeSeat,
  int pot = 0,
  List<SeatView>? seats,
  int? deadline,
  WirePhase phase = WirePhase.preFlop,
  List<PokerCard> board = const <PokerCard>[],
  List<Reveal> reveals = const <Reveal>[],
  HandResult? result,
}) => RoomView(
  roomCode: 'KQ7M',
  handNumber: hand,
  phase: phase,
  activeSeat: activeSeat,
  currentHighBet: 0,
  minRaiseTo: 0,
  totalPot: pot,
  pots: const <PotView>[],
  seats: seats ?? const <SeatView>[],
  paused: false,
  turnDeadlineMs: deadline,
  spectatorCount: 0,
  board: board,
  reveals: reveals,
  result: result,
);

/// A card from its wire text, for example `card('As')`.
PokerCard card(String text) => PokerCard.parse(text);

/// `HOLE_CARDS` for [hand].
HoleCards holeCards(String first, String second, {int hand = 1}) => HoleCards(handNumber: hand, cards: [card(first), card(second)]);

Snapshot snapshot({int version = 1, int serverTime = 0, int nextActionSeq = 0, RoomView? view}) =>
    Snapshot(stateVersion: version, serverTime: serverTime, nextActionSeq: nextActionSeq, view: view ?? roomView());

// ---------------------------------------------------------------------------------------------
// App-level fakes
// ---------------------------------------------------------------------------------------------

/// A certificate fingerprint of the right shape, for tests that only need "some pin".
const String testPin = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

/// A second one, for "a different certificate".
const String otherTestPin = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';

/// A host server that never touches the native library.
class FakeHostServer implements HostServer {
  FakeHostServer({this.supported = true, this.failure, this.portNumber = 7878, this.pin = testPin});

  final bool supported;
  final HostException? failure;
  final int portNumber;

  /// The fingerprint the server reports while it runs; `null` is a server not on the network.
  final String? pin;
  int started = 0;
  RoomConfig? lastConfig;
  int ensured = 0;
  int stopped = 0;
  bool running = false;

  @override
  bool get isSupported => supported;

  @override
  int? get port => running ? portNumber : null;

  @override
  String? get fingerprint => running ? pin : null;

  @override
  Future<int> startServer() async {
    if (failure != null) throw failure!;
    running = true;
    started++;
    return portNumber;
  }

  @override
  Future<HostedRoom> hostGame({required String hostName, required RoomConfig config}) async {
    await startServer();
    lastConfig = config;
    return HostedRoom(roomCode: 'KQ7M', playerId: 'p_host', sessionToken: 'sess', hostToken: 'host-secret', port: portNumber, fingerprint: pin);
  }

  SoloConfig? lastSolo;
  int soloStarted = 0;

  @override
  Future<int> startSoloServer() async {
    if (failure != null) throw failure!;
    running = true;
    soloStarted++;
    return portNumber;
  }

  @override
  Future<HostedRoom> hostSolo({required String hostName, required SoloConfig solo}) async {
    await startSoloServer();
    lastSolo = solo;
    return HostedRoom(roomCode: 'SOLO', playerId: 'p_1', sessionToken: 'solo-sess', hostToken: 'solo-host', port: portNumber);
  }

  @override
  Future<void> ensureRunning() async => ensured++;

  @override
  Future<void> stop() async {
    running = false;
    stopped++;
  }
}

/// Everything a page test needs: fakes wired through provider overrides.
class TestHarness {
  /// [firstRun] starts with nothing accepted, like a fresh install. By default the player is past
  /// the terms and the intro, and the splash screen does not wait. [askName] leaves the first-run
  /// question for a default name unanswered.
  TestHarness({
    FakeHostServer? host,
    TokenStore? tokens,
    this.addresses = const <String>['192.168.1.5'],
    bool firstRun = false,
    bool askName = false,
    this.splash = Duration.zero,
  }) : host = host ?? FakeHostServer(),
       tokens = tokens ?? MemoryTokenStore(),
       settings = MemorySettingsStore(
         firstRun ? AppSettings.defaults : AppSettings(acceptedTerms: currentTermsVersion, introDone: true, nameAsked: !askName),
       );

  final FakeHostServer host;
  final TokenStore tokens;
  final List<String> addresses;
  final FakeNetwork network = FakeNetwork();
  final FakeWakeLock wakeLock = FakeWakeLock();
  final FakeHaptics haptics = FakeHaptics();
  final FakeSound sound = FakeSound();
  final FakeHostFinder finder = FakeHostFinder();
  final FakeKeepAlive keepAlive = FakeKeepAlive();
  final MemorySettingsStore settings;
  final Duration splash;
  DateTime clock = DateTime.fromMillisecondsSinceEpoch(1730000000000);

  /// Wraps [child] in a Refena scope with every service replaced by a fake.
  Widget scope(Widget child) => RefenaScope(
    overrides: [
      hostServerProvider.overrideWithValue(host),
      tokenStoreProvider.overrideWithValue(tokens),
      wakeLockProvider.overrideWithValue(wakeLock),
      hapticsProvider.overrideWithValue(haptics),
      soundProvider.overrideWithValue(sound),
      soundPlayerProvider.overrideWithValue(const SilentSoundPlayer()),
      hostFinderProvider.overrideWithValue(finder),
      settingsStoreProvider.overrideWithValue(settings),
      appVersionProvider.overrideWithValue(() async => '0.1.0+1'),
      initialSettingsProvider.overrideWithValue(settings.value),
      splashDurationProvider.overrideWithValue(splash),
      hostKeepAliveProvider.overrideWithValue(keepAlive),
      localAddressesProvider.overrideWithValue(() async => addresses),
      clockProvider.overrideWithValue(() => clock),
      roomClientFactoryProvider.overrideWithValue((uri, first) => RoomClient(uri: uri, firstMessage: first, transport: network.connect)),
    ],
    child: child,
  );
}

/// Records the foreground service the host would run on Android.
class FakeKeepAlive implements HostKeepAlive {
  final List<String> started = <String>[];
  int stopped = 0;

  @override
  Future<void> start(String roomCode) async => started.add(roomCode);

  @override
  Future<void> stop() async => stopped++;
}

/// Answers every search at once with [found]; set it to `null` for "nobody answered", or set
/// [manual] to complete searches by hand through [pending].
class FakeHostFinder implements HostFinder {
  DiscoveredHost? found = const DiscoveredHost('192.168.1.5:7878');
  bool manual = false;
  bool supported = true;
  final List<String> searched = <String>[];
  final List<FakeSearch> pending = <FakeSearch>[];

  /// What a typed address shows when asked for its certificate; `null` means nothing answered.
  String? shown = testPin;

  /// Addresses that answer plain HTTP like a host of an older version.
  final Set<String> plainHosts = <String>{};

  @override
  Future<bool> speaksPlainHttp(String hostAndPort) async => plainHosts.contains(hostAndPort);

  /// Every address whose certificate was looked at.
  final List<String> fingerprintRequests = <String>[];

  /// Every scan for open games, in the order they were started.
  final List<FakeBrowse> browses = <FakeBrowse>[];

  @override
  LobbyBrowse browse() {
    final browse = FakeBrowse();
    browses.add(browse);
    return browse;
  }

  @override
  Future<String?> fingerprintOf(String hostAndPort) async {
    fingerprintRequests.add(hostAndPort);
    return shown;
  }

  @override
  bool get isSupported => supported;

  @override
  HostSearch search(String roomCode) {
    searched.add(roomCode);
    final search = FakeSearch();
    if (manual) {
      pending.add(search);
    } else {
      search.complete(found);
    }
    return search;
  }
}

/// A scan the test drives by hand: call [show] to make games appear, [finish] to end it.
class FakeBrowse implements LobbyBrowse {
  final StreamController<List<DiscoveredLobby>> _updates = StreamController<List<DiscoveredLobby>>.broadcast();
  final Completer<void> _done = Completer<void>();
  bool cancelled = false;

  @override
  Stream<List<DiscoveredLobby>> get lobbies => _updates.stream;

  @override
  Future<void> get done => _done.future;

  void show(List<DiscoveredLobby> lobbies) => _updates.add(lobbies);

  void finish() {
    if (!_done.isCompleted) _done.complete();
    unawaited(_updates.close());
  }

  @override
  void cancel() {
    cancelled = true;
    finish();
  }
}

class FakeSearch implements HostSearch {
  final Completer<DiscoveredHost?> _done = Completer<DiscoveredHost?>();
  bool cancelled = false;

  void complete(DiscoveredHost? host) {
    if (!_done.isCompleted) _done.complete(host);
  }

  @override
  Future<DiscoveredHost?> get result => _done.future;

  @override
  void cancel() {
    cancelled = true;
    complete(null);
  }
}

class FakeHaptics extends Haptics {
  FakeHaptics();

  int turns = 0;
  int taps = 0;

  /// Every cue the app asked a pulse for, in order.
  final List<SoundCue> cues = <SoundCue>[];

  @override
  Future<void> forCue(SoundCue cue) async => cues.add(cue);

  @override
  Future<void> yourTurn() async => turns++;

  @override
  Future<void> tap() async => taps++;
}

/// Remembers the clips it was asked to play.
class RecordingSoundPlayer implements SoundPlayer {
  final List<String> played = <String>[];

  @override
  Future<void> play(String asset, {double volume = 1}) async => played.add(asset);
}

class FakeSound extends Sound {
  FakeSound() : super(player: const SilentSoundPlayer());

  /// Every cue asked for, in order.
  final List<SoundCue> cues = <SoundCue>[];

  int get turns => cues.where((cue) => cue == SoundCue.turn).length;

  @override
  Future<void> play(SoundCue cue) async => cues.add(cue);
}

class FakeWakeLock implements WakeLock {
  int enabled = 0;
  int disabled = 0;

  @override
  Future<void> enable() async => enabled++;

  @override
  Future<void> disable() async => disabled++;
}

SeatView seatView(
  int index,
  String name, {
  int chips = 1000,
  int bet = 0,
  bool folded = false,
  bool allIn = false,
  bool away = false,
  bool connected = true,
  bool hasCards = false,
}) => SeatView(
  seatIndex: index,
  playerId: 'p_$index',
  name: name,
  chips: chips,
  streetBet: bet,
  hasFolded: folded,
  isAllIn: allIn,
  isSittingOut: away,
  isConnected: connected,
  hasCards: hasCards,
);

/// Records the links the app asked to open, and answers with [result].
class FakeExternalLinks implements ExternalLinks {
  FakeExternalLinks([this.result = LinkResult.opened]);

  LinkResult result;
  final List<Uri> requested = <Uri>[];

  @override
  Future<LinkResult> open(Uri url) async {
    requested.add(url);
    return result;
  }
}
