// lib/infra/sync/background_grace/method_channel_background_grace_gateway.dart
//
// Prórroga de iOS (`beginBackgroundTask`) del lado nativo:
// `ios/Runner/BackgroundGrace.swift`. El canal es el mismo en los dos lados.

import 'dart:async';

import 'package:flutter/services.dart';

import 'background_grace_gateway.dart';
import 'pending_photos_notice.dart';

class MethodChannelBackgroundGraceGateway implements BackgroundGraceGateway {
  MethodChannelBackgroundGraceGateway({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  /// Mismo valor que `BackgroundGrace.channelName` en Swift.
  static const String channelName = 'com.gustagua.gpg/background_grace';

  final MethodChannel _channel;
  final StreamController<BackgroundGraceSignal> _signals =
      StreamController<BackgroundGraceSignal>.broadcast();

  Future<dynamic> _onNativeCall(MethodCall call) async {
    final signal = switch (call.method) {
      'ending' => BackgroundGraceSignal.ending,
      'expired' => BackgroundGraceSignal.expired,
      _ => null,
    };
    if (signal != null && !_signals.isClosed) _signals.add(signal);
    return null;
  }

  Map<String, Object> _args(PendingPhotosNotice n) => {
    'remainingPhotos': n.remainingPhotos,
    'title': n.title,
    'body': n.body,
  };

  @override
  Future<bool> begin(PendingPhotosNotice notice) async =>
      await _channel.invokeMethod<bool>('begin', _args(notice)) ?? false;

  @override
  Future<void> updateNotice(PendingPhotosNotice notice) =>
      _channel.invokeMethod<void>('update', _args(notice));

  @override
  Future<void> end(PendingPhotosNotice notice) =>
      _channel.invokeMethod<void>('end', _args(notice));

  @override
  Stream<BackgroundGraceSignal> get signals => _signals.stream;
}
