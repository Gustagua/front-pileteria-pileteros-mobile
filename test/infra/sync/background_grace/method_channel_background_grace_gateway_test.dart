// test/infra/sync/background_grace/method_channel_background_grace_gateway_test.dart
//
// M-38a: lo que Dart le pide al nativo de iOS (canal, nombres y argumentos) y
// los avisos que el nativo le manda.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/background_grace/background_grace_gateway.dart';
import 'package:gpg/infra/sync/background_grace/method_channel_background_grace_gateway.dart';
import 'package:gpg/infra/sync/background_grace/pending_photos_notice.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelName = 'com.gustagua.gpg/background_grace';
  const channel = MethodChannel(channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late Object? beginResult;
  late MethodChannelBackgroundGraceGateway gateway;

  setUp(() {
    calls = [];
    beginResult = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'begin' ? beginResult : null;
    });
    gateway = MethodChannelBackgroundGraceGateway(channel: channel);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
  });

  test('el nombre del canal es el mismo que en Swift', () {
    expect(MethodChannelBackgroundGraceGateway.channelName, channelName);
  });

  test(
    'begin: manda cuenta, título y texto, y devuelve lo que dice iOS',
    () async {
      final granted = await gateway.begin(PendingPhotosNotice.forRemaining(3));
      expect(granted, isTrue);
      expect(calls.single.method, 'begin');
      expect(calls.single.arguments, {
        'remainingPhotos': 3,
        'title': 'Quedan 3 fotos por enviar',
        'body': 'Abre la app para terminar de enviarlas.',
      });
    },
  );

  test(
    'begin: iOS no la da (false) y un null del nativo también es false',
    () async {
      beginResult = false;
      expect(await gateway.begin(PendingPhotosNotice.forRemaining(1)), isFalse);
      beginResult = null;
      expect(await gateway.begin(PendingPhotosNotice.forRemaining(1)), isFalse);
    },
  );

  test(
    'updateNotice y end usan «update» y «end» con el mismo formato',
    () async {
      await gateway.updateNotice(PendingPhotosNotice.forRemaining(2));
      await gateway.end(PendingPhotosNotice.forRemaining(0));
      expect(calls.map((c) => c.method), ['update', 'end']);
      expect((calls.last.arguments as Map)['remainingPhotos'], 0);
    },
  );

  test('una falla del canal se propaga (quien lo usa la atrapa)', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });
    expect(
      gateway.begin(PendingPhotosNotice.forRemaining(1)),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'el nativo avisa «ending» y «expired»; lo desconocido se ignora',
    () async {
      final seen = <BackgroundGraceSignal>[];
      gateway.signals.listen(seen.add);

      Future<void> fromNative(String method) async {
        await messenger.handlePlatformMessage(
          channelName,
          const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
          (_) {},
        );
      }

      await fromNative('ending');
      await fromNative('algo-que-no-existe');
      await fromNative('expired');
      await Future<void>.delayed(Duration.zero);
      expect(seen, [
        BackgroundGraceSignal.ending,
        BackgroundGraceSignal.expired,
      ]);
    },
  );
}
