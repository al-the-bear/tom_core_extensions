// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The client of a relay's `/v1` API: pairing, links and the mailbox.
///
/// - **Pairing:** `POST /v1/pair` allocates the nameplate and its join
///   ticket; both sides open the WebSocket `/v1/pair/<number><ticket>`,
///   whose binary frames the relay forwards ([TomRelayClient.host],
///   [TomRelayClient.join]).
/// - **Link:** the WebSocket `/v1/link/<link-id>`, with the instance token
///   when the relay runs in token mode ([TomRelayClient.link]).
/// - **Mailbox:** `PUT /v1/mailbox/<recipient>/<item-id>` with the instance
///   token and `Tsm-Expires`; listing, fetching and deleting each with a
///   fresh recipient's proof, opened by the recipient's key
///   ([TomRelayRecipientKey]) and sent back only when its text names this
///   relay and this mailbox (`tomRelayProofToken`).
///
/// Every request and every WebSocket opened waits for its turn on the
/// relay's [TomRelayPacer] (shared by every client of that relay in the
/// process), so a client stays under the relay's per-address limits; a `429`
/// with `Retry-After` is waited out and asked again once. Every credential
/// travels as `Authorization: Bearer`. The relay sees what the client sends:
/// encrypt pairing and link payloads end to end, and mailbox items to the
/// recipient.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:tom_secure_link/tom_secure_link.dart';

import '../recipient_proof.dart';
import 'relay_pacer.dart';

/// Why a relay request failed, for an application to say in its own words.
enum TomRelayFailure {
  /// The relay was not reachable.
  unreachable,

  /// The relay did not answer in time.
  timeout,

  /// The client's own pacing budget is spent for now.
  rateLimited,

  /// The relay refused the connection or request, saying why.
  refused,

  /// A link needs an instance token.
  tokenNeeded,

  /// The relay does not serve this address.
  addressNotServed,

  /// No pairing waits under the nameplate.
  noPairingWaits,

  /// Two sides are connected already.
  pairingFull,

  /// The relay's limits are reached.
  limitsReached,

  /// The relay allocated no nameplate.
  noNameplate,

  /// A nameplate without its join ticket.
  codeWithoutTicket,

  /// Not a link id.
  notALinkId,

  /// The relay did not take a mailbox item.
  itemRefused,

  /// The proof challenge failed or did not open.
  proofFailed,

  /// The proof challenge names another relay or mailbox.
  proofForeign,

  /// A mailbox read or delete failed.
  mailboxFailed,

  /// The relay closed the channel.
  closed,

  /// The channel broke.
  broke,
}

/// A relay request that failed.
final class TomRelayClientException implements Exception {
  /// A failure of the relay [relay], said by [message].
  const TomRelayClientException(
    this.relay,
    this.message, {
    this.failure,
    this.params = const {},
  });

  /// The relay's address.
  final String relay;

  /// For people.
  final String message;

  /// Why, when known.
  final TomRelayFailure? failure;

  /// The details of [failure] (a nameplate, the relay's own words, ...).
  final Map<String, Object?> params;

  @override
  String toString() => 'TomRelayClientException($relay): $message';
}

/// A WebSocket upgrade the relay answered with [status] instead of 101, and
/// the relay's [message] (its JSON `error`), if any.
final class TomRelayUpgradeRefused implements Exception {
  /// A refusal; [retryAfter] from the answer's `Retry-After`.
  const TomRelayUpgradeRefused(this.status, this.message, {this.retryAfter});

  /// The HTTP status.
  final int status;

  /// How long the relay asks to wait (a `429`), or null.
  final Duration? retryAfter;

  /// What the relay said.
  final String? message;

  @override
  String toString() => 'TomRelayUpgradeRefused($status): $message';
}

/// A pairing channel or link: binary frames both ways.
abstract interface class TomRelayChannelConnection {
  /// The nameplate (`<number><ticket>`) or link id.
  String get nameplate;

  /// The frames the other side sent. It ends when the channel ends; a
  /// refusal of the relay arrives as a [TomRelayClientException].
  Stream<List<int>> get incoming;

  /// Completes when the first frame of the other side arrives.
  Future<void> get joined;

  /// Sends a binary frame.
  void send(List<int> bytes);

  /// Ends the channel.
  Future<void> close();
}

/// One waiting mailbox item, as a listing names it.
final class TomRelayMailboxEntry {
  /// The item [itemId] of [size] bytes.
  const TomRelayMailboxEntry({
    required this.itemId,
    required this.size,
    this.received,
    this.expires,
  });

  /// Its id.
  final String itemId;

  /// Its size in bytes.
  final int size;

  /// When it arrived.
  final DateTime? received;

  /// When it is deleted.
  final DateTime? expires;
}

/// A mailbox's recipient as a client holds it: its mailbox id, the claim it
/// posts for a proof challenge, and the key that opens the sealed proof.
abstract interface class TomRelayRecipientKey {
  /// The mailbox (recipient id).
  String get recipient;

  /// The claim posted to the challenge (the recipient's public key in the
  /// proof's text form).
  String get claim;

  /// The first word of the proof texts this key's proof seals.
  String get proofVersion;

  /// The proof text of the sealed challenge [sealed].
  Future<String> openProof(Uint8List sealed);
}

/// The recipient of the built-in proof ([TomRelayHybridKeyProof]): a
/// hybrid (X-Wing) slot key pair.
final class TomRelayHybridRecipientKey implements TomRelayRecipientKey {
  /// The recipient holding [key].
  const TomRelayHybridRecipientKey(this.key);

  /// The key pair.
  final TomHybridSlotKeyPair key;

  @override
  String get recipient => TomRelayHybridKeyProof.mailboxOf(key.publicKey);

  @override
  String get claim => TomRelayHybridKeyProof.claimOf(key.publicKey);

  @override
  String get proofVersion => TomRelayHybridKeyProof.proofVersion;

  @override
  Future<String> openProof(Uint8List sealed) =>
      TomRelayHybridKeyProof.open(sealed, key);
}

/// The letters of a join ticket (as the relay hands them out).
const String tomRelayClientTicketLetters = 'abcdefghjkmnpqrstuvwxyz';

final _ticketed = RegExp('^[1-9][0-9]{0,2}[$tomRelayClientTicketLetters]{4}\$');

final _linkId = RegExp(r'^[A-Za-z0-9_-]{8,128}$');

/// The client of the relay at [address] (`https://relay.example`, a path
/// prefix allowed).
final class TomRelayClient {
  /// The relay at [address] with the instance [token] (null: none; pairing
  /// needs none, a mailbox put and a link do in token mode); requests go
  /// through [httpClient] (default a fresh client), WebSockets through
  /// [connect] (default [tomRelayWebSocket]), each in its turn on [pacer]
  /// (default the relay's in this process, [TomRelayPacer.of]).
  TomRelayClient(
    this.address, {
    this.token,
    http.Client? httpClient,
    Future<WebSocket> Function(Uri url, Map<String, String> headers)? connect,
    TomRelayPacer? pacer,
    this.timeout = const Duration(seconds: 30),
  }) : _http = httpClient ?? http.Client(),
       _connect = connect ?? tomRelayWebSocket,
       pacer = pacer ?? TomRelayPacer.of(address.toString());

  /// The relay's address.
  final Uri address;

  /// The instance token, or null.
  final String? token;

  /// How long a request may take.
  final Duration timeout;

  /// Where the requests wait for their turn.
  final TomRelayPacer pacer;

  final http.Client _http;
  final Future<WebSocket> Function(Uri url, Map<String, String> headers)
  _connect;

  Uri get _base {
    final path = address.path.endsWith('/')
        ? address.path.substring(0, address.path.length - 1)
        : address.path;
    return address.replace(path: path);
  }

  Uri _url(String path) => _base.replace(path: '${_base.path}$path');

  Uri _ws(String path) =>
      _url(path).replace(scheme: _base.scheme == 'https' ? 'wss' : 'ws');

  TomRelayClientException _failure(
    String message, [
    TomRelayFailure? failure,
    Map<String, Object?> params = const {},
  ]) => TomRelayClientException(
    address.toString(),
    message,
    failure: failure,
    params: params,
  );

  Map<String, String> get _tokenHeader => {
    if (token != null && token!.isNotEmpty) 'authorization': 'Bearer $token',
  };

  /// The relay's message in an error answer, or the status.
  static String _reason(http.Response r) {
    try {
      final json = jsonDecode(utf8.decode(r.bodyBytes));
      final error = json is Map ? json['error'] : null;
      if (error is String) return error;
    } on FormatException {
      // Not the relay's JSON (a proxy's page).
    }
    return 'HTTP ${r.statusCode}';
  }

  /// Waits for the next request's turn; a spent budget is said.
  Future<void> _turn() async {
    try {
      await pacer.turn();
    } on TomRelayBudgetSpent catch (e) {
      throw _failure(
        'this client has made as many requests to it as it may for now; the '
        'next one goes at ${e.until.toLocal()}',
        TomRelayFailure.rateLimited,
        {'until': e.until},
      );
    }
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    var r = await _sendOnce(method, path, headers: headers, body: body);
    if (r.statusCode == 429 &&
        await pacer.waitOut(tomRelayRetryAfter(r.headers['retry-after']))) {
      r = await _sendOnce(method, path, headers: headers, body: body);
    }
    return r;
  }

  Future<http.Response> _sendOnce(
    String method,
    String path, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    await _turn();
    final request = http.Request(method, _url(path));
    request.headers.addAll(headers);
    if (body != null) {
      request.headers['content-type'] = 'application/octet-stream';
      request.bodyBytes = body;
    } else if (method != 'GET' && method != 'DELETE') {
      request.headers['content-type'] = 'application/octet-stream';
    }
    try {
      final streamed = await _http.send(request).timeout(timeout);
      return await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw _failure(
        'no answer within ${timeout.inSeconds} seconds',
        TomRelayFailure.timeout,
        {'seconds': timeout.inSeconds},
      );
    } on SocketException catch (e) {
      throw _failure(
        'not reachable: ${e.message}',
        TomRelayFailure.unreachable,
        {'detail': e.message},
      );
    } on http.ClientException catch (e) {
      throw _failure(
        'not reachable: ${e.message}',
        TomRelayFailure.unreachable,
        {'detail': e.message},
      );
    }
  }

  Future<TomRelayChannelConnection> _open(
    String path,
    String nameplate,
    Map<String, String> headers,
  ) async {
    try {
      return await _openOnce(path, nameplate, headers);
    } on TomRelayUpgradeRefused catch (e) {
      if (e.status != 429 || !await pacer.waitOut(e.retryAfter)) {
        throw _upgradeFailure(e, nameplate);
      }
    }
    try {
      return await _openOnce(path, nameplate, headers);
    } on TomRelayUpgradeRefused catch (e) {
      throw _upgradeFailure(e, nameplate);
    }
  }

  /// One WebSocket opened in its turn; a refused upgrade is rethrown.
  Future<TomRelayChannelConnection> _openOnce(
    String path,
    String nameplate,
    Map<String, String> headers,
  ) async {
    await _turn();
    final WebSocket socket;
    try {
      socket = await _connect(_ws(path), headers).timeout(timeout);
    } on TomRelayUpgradeRefused {
      rethrow;
    } on WebSocketException catch (e) {
      throw _failure(
        'it refused the connection: ${e.message}',
        TomRelayFailure.refused,
        {'detail': e.message},
      );
    } on TimeoutException {
      throw _failure(
        'no answer within ${timeout.inSeconds} seconds',
        TomRelayFailure.timeout,
        {'seconds': timeout.inSeconds},
      );
    } on SocketException catch (e) {
      throw _failure(
        'not reachable: ${e.message}',
        TomRelayFailure.unreachable,
        {'detail': e.message},
      );
    } on HttpException catch (e) {
      throw _failure(
        'not reachable: ${e.message}',
        TomRelayFailure.unreachable,
        {'detail': e.message},
      );
    }
    return _SocketChannel(this, socket, nameplate);
  }

  /// What a refused upgrade means: the relay's own message, else the status
  /// said for people.
  TomRelayClientException _upgradeFailure(
    TomRelayUpgradeRefused e,
    String nameplate,
  ) {
    final said = e.message;
    if (said != null && const {403, 409, 429}.contains(e.status)) {
      return _failure(said, TomRelayFailure.refused, {'detail': said});
    }
    return switch (e.status) {
      401 => _failure(
        'it opens links only for holders of an instance token',
        TomRelayFailure.tokenNeeded,
      ),
      403 => _failure(
        'it does not serve this address',
        TomRelayFailure.addressNotServed,
      ),
      404 => _failure(
        'no pairing waits under $nameplate',
        TomRelayFailure.noPairingWaits,
        {'nameplate': nameplate},
      ),
      409 => _failure(
        'two sides are connected to $nameplate already',
        TomRelayFailure.pairingFull,
        {'nameplate': nameplate},
      ),
      429 => _failure(
        'its limits are reached; try again later',
        TomRelayFailure.limitsReached,
      ),
      _ => _failure(
        said ?? 'it refused the connection (HTTP ${e.status})',
        TomRelayFailure.refused,
        {'detail': said ?? 'HTTP ${e.status}'},
      ),
    };
  }

  /// Allocates a nameplate and opens the pairing channel under it; its
  /// [TomRelayChannelConnection.nameplate] (`<number><ticket>`) is what the
  /// other side joins.
  Future<TomRelayChannelConnection> host() async {
    final r = await _send('POST', '/v1/pair');
    if (r.statusCode != 200) {
      throw _failure(
        'it allocates no nameplate: ${_reason(r)}',
        TomRelayFailure.noNameplate,
        {'detail': _reason(r)},
      );
    }
    final String nameplate;
    try {
      final json = jsonDecode(r.body) as Map;
      nameplate = '${json['nameplate'] as String}${json['ticket'] as String}';
    } on Object {
      throw _failure(
        'it answered no nameplate and join ticket',
        TomRelayFailure.noNameplate,
        {'detail': ''},
      );
    }
    if (!_ticketed.hasMatch(nameplate)) {
      throw _failure(
        'it answered no nameplate with a join ticket',
        TomRelayFailure.noNameplate,
        {'detail': ''},
      );
    }
    return _open('/v1/pair/$nameplate', nameplate, const {});
  }

  /// Joins the pairing under [nameplate] (`<number><ticket>`).
  Future<TomRelayChannelConnection> join(String nameplate) {
    if (!_ticketed.hasMatch(nameplate)) {
      throw _failure(
        'the nameplate has no join ticket ($nameplate)',
        TomRelayFailure.codeWithoutTicket,
      );
    }
    return _open('/v1/pair/$nameplate', nameplate, const {});
  }

  /// Opens the link [linkId] (8–128 of `A-Z a-z 0-9 _ -`), with the
  /// instance token.
  Future<TomRelayChannelConnection> link(String linkId) {
    if (!_linkId.hasMatch(linkId)) {
      throw _failure('not a link id: $linkId', TomRelayFailure.notALinkId, {
        'link': linkId,
      });
    }
    return _open('/v1/link/$linkId', linkId, _tokenHeader);
  }

  /// Leaves [bytes] for [recipient] as [itemId] until [expires].
  Future<void> put(
    String recipient,
    String itemId,
    List<int> bytes,
    DateTime expires,
  ) async {
    final r = await _send(
      'PUT',
      '/v1/mailbox/$recipient/${Uri.encodeComponent(itemId)}',
      headers: {
        ..._tokenHeader,
        'tsm-expires': expires.toUtc().toIso8601String(),
      },
      body: bytes,
    );
    if (r.statusCode != 201 && r.statusCode != 200) {
      throw _failure(
        'it did not take the item: ${_reason(r)}',
        TomRelayFailure.itemRefused,
        {'detail': _reason(r), 'status': r.statusCode},
      );
    }
  }

  /// A fresh proof of [me] for one request: the challenge opened, its text
  /// checked to name this relay and [me]'s mailbox.
  Future<String> _proof(TomRelayRecipientKey me) async {
    final r = await _send(
      'POST',
      '/v1/mailbox/${me.recipient}/challenge',
      body: utf8.encode(me.claim),
    );
    if (r.statusCode != 200) {
      throw _failure(
        'it gave no proof challenge: ${_reason(r)}',
        TomRelayFailure.proofFailed,
        {'detail': _reason(r)},
      );
    }
    final String text;
    try {
      text = await me.openProof(r.bodyBytes);
    } on Object catch (e) {
      throw _failure(
        'its proof challenge does not open: $e',
        TomRelayFailure.proofFailed,
        {'detail': '$e'},
      );
    }
    final proof = tomRelayProofToken(
      text,
      version: me.proofVersion,
      relay: _base.authority,
      recipient: me.recipient,
    );
    if (proof == null) {
      throw _failure(
        'its proof challenge is not this relay\'s for this mailbox: nothing '
        'was sent back',
        TomRelayFailure.proofForeign,
      );
    }
    return proof;
  }

  /// A mailbox request of [me] with a fresh proof (each is good for one
  /// request), asked again once with another when the relay refuses it.
  Future<http.Response> _proven(
    TomRelayRecipientKey me,
    String method,
    String path,
  ) async {
    for (var attempt = 0; ; attempt++) {
      final proof = await _proof(me);
      final r = await _send(
        method,
        path,
        headers: {'authorization': 'Bearer $proof'},
      );
      if (r.statusCode != 401 || attempt > 0) return r;
    }
  }

  /// The items waiting for [me].
  Future<List<TomRelayMailboxEntry>> list(TomRelayRecipientKey me) async {
    final r = await _proven(me, 'GET', '/v1/mailbox/${me.recipient}');
    if (r.statusCode != 200) {
      throw _failure(
        'it lists no mailbox: ${_reason(r)}',
        TomRelayFailure.mailboxFailed,
        {'detail': _reason(r)},
      );
    }
    final items = (jsonDecode(r.body) as Map)['items'] as List;
    return [
      for (final i in items.cast<Map>())
        TomRelayMailboxEntry(
          itemId: i['id'] as String,
          size: (i['size'] as num?)?.toInt() ?? 0,
          received: DateTime.tryParse('${i['received']}'),
          expires: DateTime.tryParse('${i['expires']}'),
        ),
    ];
  }

  /// The bytes of [itemId] for [me].
  Future<Uint8List> fetch(TomRelayRecipientKey me, String itemId) async {
    final r = await _proven(
      me,
      'GET',
      '/v1/mailbox/${me.recipient}/${Uri.encodeComponent(itemId)}',
    );
    if (r.statusCode != 200) {
      throw _failure(
        'it has no item $itemId: ${_reason(r)}',
        TomRelayFailure.mailboxFailed,
        {'detail': _reason(r)},
      );
    }
    return r.bodyBytes;
  }

  /// Deletes [itemId] for [me] (an item already gone is no failure).
  Future<void> delete(TomRelayRecipientKey me, String itemId) async {
    final r = await _proven(
      me,
      'DELETE',
      '/v1/mailbox/${me.recipient}/${Uri.encodeComponent(itemId)}',
    );
    if (r.statusCode != 204 && r.statusCode != 200 && r.statusCode != 404) {
      throw _failure(
        'it did not delete $itemId: ${_reason(r)}',
        TomRelayFailure.mailboxFailed,
        {'detail': _reason(r)},
      );
    }
  }

  /// Closes the HTTP client.
  void close() => _http.close();
}

/// A WebSocket to the relay as a pairing channel or link.
final class _SocketChannel implements TomRelayChannelConnection {
  _SocketChannel(this.client, this.socket, this.nameplate) {
    socket.listen(
      (message) {
        // Text frames are the relay's keepalive: ignored.
        if (message is List<int>) {
          if (!_joined.isCompleted) _joined.complete();
          _in.add(message);
        }
      },
      onDone: () {
        final code = socket.closeCode;
        // 1000 and 4000 (the other side left) end the channel; anything
        // else is the relay's refusal, said as such.
        if (!_closed &&
            code != null &&
            code != 1000 &&
            code != 4000 &&
            code != 1005) {
          final reason = socket.closeReason;
          _in.addError(
            reason != null && reason.isNotEmpty
                ? TomRelayClientException(
                    client.address.toString(),
                    reason,
                    failure: TomRelayFailure.refused,
                    params: {'detail': reason, 'code': code},
                  )
                : TomRelayClientException(
                    client.address.toString(),
                    'it closed the channel ($code)',
                    failure: TomRelayFailure.closed,
                    params: {'detail': '$code', 'code': code},
                  ),
          );
        }
        unawaited(_in.close());
      },
      onError: (Object e) {
        _in.addError(
          TomRelayClientException(
            client.address.toString(),
            'the channel broke: $e',
            failure: TomRelayFailure.broke,
            params: {'detail': '$e'},
          ),
        );
      },
      cancelOnError: false,
    );
  }

  final TomRelayClient client;
  final WebSocket socket;

  @override
  final String nameplate;

  final StreamController<List<int>> _in = StreamController();
  final Completer<void> _joined = Completer();
  bool _closed = false;

  @override
  Stream<List<int>> get incoming => _in.stream;

  @override
  Future<void> get joined => _joined.future;

  @override
  void send(List<int> bytes) {
    if (_closed) return;
    socket.add(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await socket.close(1000);
  }
}

/// Opens the WebSocket [url] (`ws:` or `wss:`) with [headers], doing the
/// handshake itself so a refusal keeps its status and the relay's message
/// ([TomRelayUpgradeRefused]); dart:io's `WebSocket.connect` keeps neither.
Future<WebSocket> tomRelayWebSocket(
  Uri url,
  Map<String, String> headers,
) async {
  final client = HttpClient();
  try {
    final key = base64.encode(
      List<int>.generate(16, (_) => _keyRandom.nextInt(256)),
    );
    final request = await client.getUrl(
      url.replace(scheme: url.scheme == 'wss' ? 'https' : 'http'),
    );
    request.followRedirects = false;
    request.headers
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('sec-websocket-version', '13')
      ..set('sec-websocket-key', key);
    headers.forEach(request.headers.set);
    final response = await request.close();
    if (response.statusCode != HttpStatus.switchingProtocols) {
      String? message;
      try {
        final json = jsonDecode(await utf8.decodeStream(response));
        final error = json is Map ? json['error'] : null;
        if (error is String) message = error;
      } on FormatException {
        // Not the relay's JSON.
      }
      throw TomRelayUpgradeRefused(
        response.statusCode,
        message,
        retryAfter: tomRelayRetryAfter(
          response.headers.value(HttpHeaders.retryAfterHeader),
        ),
      );
    }
    final accept = base64.encode(
      sha1
          .convert(utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
          .bytes,
    );
    if (response.headers.value('sec-websocket-accept') != accept) {
      throw const WebSocketException('the handshake answer does not match');
    }
    final socket = await response.detachSocket();
    return WebSocket.fromUpgradedSocket(socket, serverSide: false);
  } finally {
    client.close();
  }
}

final _keyRandom = Random.secure();
