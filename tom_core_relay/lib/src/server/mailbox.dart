// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The mailboxes: items waiting for one recipient up to 30 days, in a blob
/// store (one file per item, a small JSON index per recipient, no
/// database), read and deleted only by whoever proves to be the recipient
/// (`recipient_proof.dart`).
///
/// - **Recipient:** an id of 52 lower-case base32 characters by default
///   (the base32 SHA-256 of the recipient's public key); a mailbox with
///   another `isRecipient` takes other ids.
/// - **Items:** opaque bytes, encrypted to the recipient by the sender; the
///   relay never reads them.
/// - **Limits:** 1 MB per item, 200 items or 50 MB per recipient, 50 items
///   or 10 MB per sender and recipient, at most 30 days.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'relay_config.dart';

/// The header a mailbox put names the item's expiry in (an ISO 8601
/// date-time). Its name is the one the relay's first clients send.
const String tomRelayExpiresHeader = 'tsm-expires';

/// A refused mailbox or proof request: the HTTP [status] and the [message]
/// answered, with [retryAfter] for a 429.
final class TomRelayRefused implements Exception {
  /// A refusal.
  const TomRelayRefused(this.status, this.message, {this.retryAfter});

  /// The HTTP status.
  final int status;

  /// For people.
  final String message;

  /// When to try again (a 429).
  final Duration? retryAfter;

  @override
  String toString() => 'TomRelayRefused($status): $message';
}

/// One waiting item, as the index keeps it and a listing answers it.
final class TomRelayItem {
  /// The item [id] of [size] bytes, received at [received], kept until
  /// [expires].
  const TomRelayItem({
    required this.id,
    required this.size,
    required this.received,
    required this.expires,
    this.sender,
  });

  /// From [toJson].
  factory TomRelayItem.fromJson(Map<String, Object?> json) => TomRelayItem(
    id: json['id'] as String,
    size: json['size'] as int,
    received: DateTime.parse(json['received'] as String),
    expires: DateTime.parse(json['expires'] as String),
    sender: json['sender'] as String?,
  );

  /// Its id.
  final String id;

  /// Its size in bytes.
  final int size;

  /// When it arrived.
  final DateTime received;

  /// When it is deleted.
  final DateTime expires;

  /// Who put it ([tomRelaySender]), for the per-sender quota; null
  /// for an item put before the relay kept it.
  final String? sender;

  /// The listing's JSON (the sender is not told to the recipient).
  Map<String, Object?> toJson() => {
    'id': id,
    'size': size,
    'received': received.toUtc().toIso8601String(),
    'expires': expires.toUtc().toIso8601String(),
  };

  /// The index's JSON: [toJson] and the sender.
  Map<String, Object?> toIndexJson() => {
    ...toJson(),
    if (sender != null) 'sender': sender,
  };
}

/// Whether [text] is a recipient id of the default form: 52 lower-case
/// base32 characters (the base32 SHA-256 of a public key).
bool tomRelayIsRecipient(String text) => _recipient.hasMatch(text);

/// Whether [text] is an item id: 1–128 of `A-Z a-z 0-9 . _ -`, not
/// starting with a dot.
bool tomRelayIsItemId(String text) => _itemId.hasMatch(text);

final _recipient = RegExp(r'^[a-z2-7]{52}$');
final _itemId = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]{0,127}$');

/// The sender of a put for the per-sender quota: the instance token's
/// name, else (open mode) a hash of the caller's [address], so the index
/// keeps no address.
String tomRelaySender({String? token, required String address}) => token != null
    ? 'token:$token'
    : 'address:${sha256.convert(utf8.encode(address)).toString().substring(0, 32)}';

/// The recipient as the logs name it: its first 8 characters.
String tomRelayShortRecipient(String recipient) =>
    recipient.length <= 8 ? recipient : recipient.substring(0, 8);

/// The mailboxes over a blob store.
final class TomRelayMailbox {
  /// The mailboxes of [store] under [config], the time read from [clock];
  /// [isRecipient] says which ids name a mailbox (default
  /// [tomRelayIsRecipient]).
  TomRelayMailbox(
    this.store,
    this.config, {
    DateTime Function()? clock,
    bool Function(String)? isRecipient,
  }) : _clock = clock ?? DateTime.now,
       isRecipient = isRecipient ?? tomRelayIsRecipient;

  /// Whether a text is a recipient id this mailbox takes.
  final bool Function(String) isRecipient;

  /// Where the items and the indexes are.
  final TomBlobStore store;

  /// The settings.
  final TomRelayConfig config;
  final DateTime Function() _clock;
  final Map<String, Future<void>> _locks = {};

  static const _recipientsKey = 'recipients.json';
  static String _indexKey(String r) => 'index/$r.json';
  static String _itemKey(String r, String id) => 'items/$r/$id';

  /// Runs [body] with [recipient]'s mailbox to itself (one change at a
  /// time per recipient).
  Future<T> _locked<T>(String recipient, Future<T> Function() body) {
    final before = _locks[recipient] ?? Future<void>.value();
    final result = before.then((_) => body());
    final done = result.then<void>((_) {}, onError: (_) {});
    _locks[recipient] = done;
    unawaited(
      done.then(
        (_) => _locks.removeWhere((k, v) => k == recipient && v == done),
      ),
    );
    return result;
  }

  Future<List<TomRelayItem>> _index(String recipient) async {
    if (!await store.exists(_indexKey(recipient))) return [];
    final json = jsonDecode(
      utf8.decode(await store.getBytes(_indexKey(recipient))),
    );
    return [
      for (final e in (json as Map)['items'] as List)
        TomRelayItem.fromJson((e as Map).cast()),
    ];
  }

  Future<void> _writeIndex(String recipient, List<TomRelayItem> items) async {
    if (items.isEmpty) {
      await store.delete(_indexKey(recipient));
      await _updateRecipients((s) => s.remove(recipient));
      return;
    }
    await store.putBytes(
      key: _indexKey(recipient),
      bytes: utf8.encode(
        jsonEncode({
          'items': [for (final i in items) i.toIndexJson()],
        }),
      ),
      mediaType: 'application/json',
    );
    await _updateRecipients((s) => s.add(recipient));
  }

  Future<Set<String>> _recipients() async {
    if (!await store.exists(_recipientsKey)) return {};
    final json = jsonDecode(utf8.decode(await store.getBytes(_recipientsKey)));
    return {for (final r in json as List) '$r'};
  }

  Future<void> _recipientsLock = Future.value();

  Future<void> _updateRecipients(void Function(Set<String>) change) {
    final run = _recipientsLock.then((_) async {
      final set = await _recipients();
      final before = set.length;
      change(set);
      if (set.length == before) return;
      await store.putBytes(
        key: _recipientsKey,
        bytes: utf8.encode(jsonEncode(set.toList()..sort())),
        mediaType: 'application/json',
      );
    });
    _recipientsLock = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Stores [bytes] as [itemId] for [recipient] until [expires], put by
  /// [sender] ([tomRelaySender]). Throws [TomRelayRefused]:
  /// 400 for a malformed id or expiry, 409 when the id exists, 413 for a
  /// large item, 429 when the mailbox is full or holds as much from
  /// [sender] as one sender may leave there.
  Future<void> put(
    String recipient,
    String itemId,
    Uint8List bytes,
    DateTime expires, {
    required String sender,
  }) {
    _checkIds(recipient, itemId);
    final now = _clock();
    if (!expires.isAfter(now)) {
      throw const TomRelayRefused(400, 'Tsm-Expires lies in the past');
    }
    if (expires.isAfter(now.add(config.maxExpiry))) {
      throw TomRelayRefused(
        400,
        'Tsm-Expires lies more than ${config.maxExpiry.inDays} days ahead',
      );
    }
    if (bytes.length > config.itemBytes) {
      throw TomRelayRefused(
        413,
        'an item has at most ${config.itemBytes} bytes',
      );
    }
    return _locked(recipient, () async {
      final items = await _index(recipient);
      if (items.any((i) => i.id == itemId)) {
        throw TomRelayRefused(409, 'the item $itemId exists');
      }
      Duration nextExpiry(Iterable<TomRelayItem> of) {
        final next = of.isEmpty
            ? const Duration(hours: 1)
            : of
                  .map((i) => i.expires)
                  .reduce((a, b) => a.isBefore(b) ? a : b)
                  .difference(now);
        return next.isNegative ? const Duration(minutes: 10) : next;
      }

      final held = items.fold<int>(0, (n, i) => n + i.size);
      if (items.length >= config.itemsPerRecipient ||
          held + bytes.length > config.bytesPerRecipient) {
        throw TomRelayRefused(
          429,
          'the mailbox is full (${config.itemsPerRecipient} items or '
          '${config.bytesPerRecipient} bytes)',
          retryAfter: nextExpiry(items),
        );
      }
      final own = [
        for (final i in items)
          if (i.sender == sender) i,
      ];
      final ownBytes = own.fold<int>(0, (n, i) => n + i.size);
      if (own.length >= config.itemsPerSender ||
          ownBytes + bytes.length > config.bytesPerSender) {
        throw TomRelayRefused(
          429,
          'the mailbox holds as much from this sender as one sender may '
          'leave there (${config.itemsPerSender} items or '
          '${config.bytesPerSender} bytes)',
          retryAfter: nextExpiry(own),
        );
      }
      await store.putBytes(key: _itemKey(recipient, itemId), bytes: bytes);
      await _writeIndex(recipient, [
        ...items,
        TomRelayItem(
          id: itemId,
          size: bytes.length,
          received: now,
          expires: expires,
          sender: sender,
        ),
      ]);
    });
  }

  /// The items waiting for [recipient] (expired ones left out).
  Future<List<TomRelayItem>> list(String recipient) async {
    _checkIds(recipient, null);
    final now = _clock();
    return [
      for (final i in await _index(recipient))
        if (i.expires.isAfter(now)) i,
    ];
  }

  /// The bytes of [itemId] for [recipient], or null.
  Future<Uint8List?> fetch(String recipient, String itemId) async {
    _checkIds(recipient, itemId);
    final items = await list(recipient);
    if (!items.any((i) => i.id == itemId)) return null;
    final key = _itemKey(recipient, itemId);
    if (!await store.exists(key)) return null;
    return store.getBytes(key);
  }

  /// Deletes [itemId] for [recipient]; whether it was there.
  Future<bool> delete(String recipient, String itemId) {
    _checkIds(recipient, itemId);
    return _locked(recipient, () async {
      final items = await _index(recipient);
      final kept = [
        for (final i in items)
          if (i.id != itemId) i,
      ];
      if (kept.length == items.length) return false;
      await store.delete(_itemKey(recipient, itemId));
      await _writeIndex(recipient, kept);
      return true;
    });
  }

  /// Deletes every expired item (the expiry job); answers how many.
  Future<int> expire() async {
    final now = _clock();
    var removed = 0;
    for (final recipient in await _recipients()) {
      removed += await _locked(recipient, () async {
        final items = await _index(recipient);
        final kept = <TomRelayItem>[];
        var n = 0;
        for (final i in items) {
          if (i.expires.isAfter(now)) {
            kept.add(i);
          } else {
            await store.delete(_itemKey(recipient, i.id));
            n++;
          }
        }
        if (n > 0) await _writeIndex(recipient, kept);
        return n;
      });
    }
    return removed;
  }

  void _checkIds(String recipient, String? itemId) {
    if (!isRecipient(recipient)) {
      throw const TomRelayRefused(
        400,
        'not a recipient id (the base32 SHA-256 of the recipient)',
      );
    }
    if (itemId != null && !tomRelayIsItemId(itemId)) {
      throw const TomRelayRefused(400, 'not an item id');
    }
  }
}
