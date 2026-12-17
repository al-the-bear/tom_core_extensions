// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The end-to-end stream through a relay's tunnel: a Noise NK handshake
/// with every Diffie-Hellman paired with an ML-KEM-768 encapsulation
/// (tom_secure_link's `TomNkInitiator` / `TomNkResponder`) to the server's
/// static link key, then ChaCha20-Poly1305 transport messages, each one frame
/// (a 4-byte big-endian length, then the ciphertext of at most
/// [tomRelayTunnelMaxPlaintext] bytes of plaintext). The relay in between
/// carries the frames and reads none of them; a changed byte breaks the
/// stream.
///
/// The device's first message carries `{"protocol":1}`, the server's answer
/// `{"protocol":1,"server":"<server id>"}`, which the device checks against
/// the server it asked for. The Noise protocol name is a parameter: two
/// applications with different names never complete each other's
/// handshakes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_secure_link/tom_secure_link.dart';

/// The Noise protocol name of the tunnel stream by default.
const String tomRelayTunnelProtocolName =
    'tom-relay-tunnel-v1_NK-hybrid_25519+MLKEM768_ChaChaPoly_SHA256';

/// The largest frame of the stream (its 4-byte length excluded).
const int tomRelayTunnelMaxFrame = 1024 * 1024;

/// The largest plaintext of one transport message.
const int tomRelayTunnelMaxPlaintext = 64 * 1024;

/// The handshake or the stream failed.
final class TomRelayTunnelException implements Exception {
  /// A failure: [message].
  const TomRelayTunnelException(this.message);

  /// What failed.
  final String message;

  @override
  String toString() => 'TomRelayTunnelException: $message';
}

/// An end-to-end stream over a byte duplex: the handshake as the device
/// ([connect]) or the server ([accept]), then plaintext both ways.
final class TomRelayTunnelSession {
  TomRelayTunnelSession._(this._send, this._close);

  final void Function(Uint8List bytes) _send;
  final void Function() _close;
  late final _Frames _frames;
  late TomLinkCipher _out;
  late TomLinkCipher _in;
  final StreamController<Uint8List> _plaintext = StreamController();
  Future<void> _writing = Future.value();
  bool _closed = false;

  /// The server id the handshake named.
  late final String server;

  /// The handshake hash: unique to this session, bound to both keys.
  late final Uint8List handshakeHash;

  /// The plaintext that arrives; it ends when the stream ends.
  Stream<Uint8List> get plaintext => _plaintext.stream;

  /// Opens the device's side over [incoming] / [send]: the handshake to the
  /// server's link key [serverKey], its answer naming [server] (else it
  /// fails), under [protocolName]. Throws [TomRelayTunnelException].
  static Future<TomRelayTunnelSession> connect({
    required Stream<List<int>> incoming,
    required void Function(Uint8List bytes) send,
    required void Function() close,
    required TomLinkPublicKey serverKey,
    required String server,
    String protocolName = tomRelayTunnelProtocolName,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final s = TomRelayTunnelSession._(send, close);
    s._frames = _Frames(incoming);
    final hs = TomNkInitiator(serverKey, protocolName: protocolName);
    s._sendFrame(await hs.writeMessage1(utf8.encode('{"protocol":1}')));
    final m2 = await s._frames.next(timeout);
    if (m2 == null) {
      await s._frames.cancel();
      throw const TomRelayTunnelException('the server did not answer');
    }
    final Uint8List payload;
    final TomLinkKeys keys;
    try {
      (payload, keys) = await hs.readMessage2(m2);
    } on TomSecureLinkException catch (e) {
      await s._frames.cancel();
      throw TomRelayTunnelException('the handshake failed: ${e.message}');
    }
    final Object? hello;
    try {
      hello = jsonDecode(utf8.decode(payload));
    } on FormatException {
      await s._frames.cancel();
      throw const TomRelayTunnelException('message 2 is no JSON');
    }
    if (hello is! Map || hello['server'] != server) {
      await s._frames.cancel();
      throw const TomRelayTunnelException('the server named another identity');
    }
    s
      ..server = server
      ..handshakeHash = keys.handshakeHash
      .._out = TomLinkCipher(keys.initiatorToResponder)
      .._in = TomLinkCipher(keys.responderToInitiator);
    unawaited(s._pump());
    return s;
  }

  /// Opens the server's side over [incoming] / [send] with its link [key],
  /// naming [server], under [protocolName]. Throws
  /// [TomRelayTunnelException].
  static Future<TomRelayTunnelSession> accept({
    required Stream<List<int>> incoming,
    required void Function(Uint8List bytes) send,
    required void Function() close,
    required TomLinkKey key,
    required String server,
    String protocolName = tomRelayTunnelProtocolName,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final s = TomRelayTunnelSession._(send, close);
    s._frames = _Frames(incoming);
    final m1 = await s._frames.next(timeout);
    if (m1 == null) {
      await s._frames.cancel();
      throw const TomRelayTunnelException('the device sent nothing');
    }
    final hs = TomNkResponder(key, protocolName: protocolName);
    final Uint8List m2;
    final TomLinkKeys keys;
    try {
      await hs.readMessage1(m1);
      (m2, keys) = await hs.writeMessage2(
        utf8.encode(jsonEncode({'protocol': 1, 'server': server})),
      );
    } on TomSecureLinkException catch (e) {
      await s._frames.cancel();
      throw TomRelayTunnelException('the handshake failed: ${e.message}');
    }
    s._sendFrame(m2);
    s
      ..server = server
      ..handshakeHash = keys.handshakeHash
      .._out = TomLinkCipher(keys.responderToInitiator)
      .._in = TomLinkCipher(keys.initiatorToResponder);
    unawaited(s._pump());
    return s;
  }

  void _sendFrame(List<int> body) => _send(tomLinkFrame(body));

  Future<void> _pump() async {
    try {
      while (true) {
        final frame = await _frames.next(null);
        if (frame == null) break;
        final Uint8List plain;
        try {
          plain = _in.decrypt(frame);
        } on TomSecureLinkException {
          throw const TomRelayTunnelException('a message does not decrypt');
        }
        _plaintext.add(plain);
      }
    } on Object catch (e) {
      if (!_plaintext.isClosed) _plaintext.addError(e);
    } finally {
      await close();
    }
  }

  /// Sends [bytes], cut into messages of at most
  /// [tomRelayTunnelMaxPlaintext] bytes, in order.
  Future<void> write(List<int> bytes) {
    final data = Uint8List.fromList(bytes);
    return _writing = _writing.then((_) async {
      for (var at = 0; at < data.length; at += tomRelayTunnelMaxPlaintext) {
        if (_closed) return;
        final end = at + tomRelayTunnelMaxPlaintext < data.length
            ? at + tomRelayTunnelMaxPlaintext
            : data.length;
        _sendFrame(_out.encrypt(Uint8List.sublistView(data, at, end)));
      }
    });
  }

  /// Ends the stream.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _frames.cancel();
    // Why not awaited: a close completes once a listener took the done
    // event, and a stream nobody read never completes it.
    if (!_plaintext.isClosed) unawaited(_plaintext.close());
    _close();
  }
}

/// The frames of a byte stream (a 4-byte length, then the frame).
final class _Frames {
  _Frames(Stream<List<int>> incoming) {
    _sub = incoming.listen(
      _add,
      onError: (Object _) => _end(),
      onDone: _end,
      cancelOnError: true,
    );
  }

  late final StreamSubscription<List<int>> _sub;
  final BytesBuilder _buffer = BytesBuilder();
  final List<Uint8List> _frames = [];
  Completer<void>? _waiting;
  bool _ended = false;

  void _add(List<int> bytes) {
    _buffer.add(bytes);
    while (true) {
      final all = _buffer.toBytes();
      if (all.length < 4) return;
      final length = ByteData.sublistView(all).getUint32(0);
      if (length > tomRelayTunnelMaxFrame) return _end();
      if (all.length < 4 + length) return;
      _frames.add(Uint8List.fromList(all.sublist(4, 4 + length)));
      _buffer
        ..clear()
        ..add(all.sublist(4 + length));
      _wake();
    }
  }

  void _end() {
    _ended = true;
    _wake();
  }

  void _wake() {
    final w = _waiting;
    _waiting = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<Uint8List?> next(Duration? timeout) async {
    while (_frames.isEmpty) {
      if (_ended) return null;
      final w = _waiting = Completer<void>();
      if (timeout == null) {
        await w.future;
      } else {
        try {
          await w.future.timeout(timeout);
        } on TimeoutException {
          return null;
        }
      }
    }
    return _frames.removeAt(0);
  }

  Future<void> cancel() async {
    _end();
    await _sub.cancel();
  }
}
