# Tom Core Relay Client API Reference

The library `package:tom_core_relay_client/tom_core_relay_client.dart`, without the server (no `tom_core_server` in the package's closure): the relay client with its pacer, the tunnel's device and host sides with the end-to-end stream, and the recipient proof and tunnel wire the relay shares (`tom_core_relay` re-exports those). How they work together: `tom_core_relay`'s [relay.md](../../../tom_core_relay/doc/relay.md).

## Table of Contents

- [Overview](#overview)
- [Classes](#classes)
  - [TomRelayFailure](#tomrelayfailure)
  - [TomRelayClientException](#tomrelayclientexception)
  - [TomRelayUpgradeRefused](#tomrelayupgraderefused)
  - [TomRelayChannelConnection](#tomrelaychannelconnection)
  - [TomRelayMailboxEntry](#tomrelaymailboxentry)
  - [TomRelayRecipientKey](#tomrelayrecipientkey)
  - [TomRelayHybridRecipientKey](#tomrelayhybridrecipientkey)
  - [TomRelayClient](#tomrelayclient)
  - [TomRelayBudgetSpent](#tomrelaybudgetspent)
  - [TomRelayPacer](#tomrelaypacer)
  - [TomRelayTunnelException](#tomrelaytunnelexception)
  - [TomRelayTunnelSession](#tomrelaytunnelsession)
  - [TomRelayTunnelUnavailable](#tomrelaytunnelunavailable)
  - [TomRelayTunnelDevice](#tomrelaytunneldevice)
  - [TomRelayTunnelHost](#tomrelaytunnelhost)
  - [TomRelayClaimRefused](#tomrelayclaimrefused)
  - [TomRelayRecipientProof](#tomrelayrecipientproof)
  - [TomRelayHybridKeyProof](#tomrelayhybridkeyproof)
- [Functions, Constants and Types](#functions-constants-and-types)

## Overview

| File | Declares |
| --- | --- |
| `lib/src/relay_client.dart` | `TomRelayFailure`, `TomRelayClientException`, `TomRelayUpgradeRefused`, `TomRelayChannelConnection`, `TomRelayMailboxEntry`, `TomRelayRecipientKey`, `TomRelayHybridRecipientKey`, `tomRelayClientTicketLetters`, `TomRelayClient`, `tomRelayWebSocket` |
| `lib/src/relay_pacer.dart` | `TomRelayBudget`, `tomRelayClientBudgets`, `tomRelayLongestWait`, `TomRelayBudgetSpent`, `TomRelayPacer`, `tomRelayRetryAfter` |
| `lib/src/tunnel_session.dart` | `tomRelayTunnelProtocolName`, `tomRelayTunnelMaxFrame`, `tomRelayTunnelMaxPlaintext`, `TomRelayTunnelException`, `TomRelayTunnelSession` |
| `lib/src/tunnel_clients.dart` | `tomRelayTunnelRelayAddress`, `TomRelayTunnelUnavailable`, `TomRelayTunnelDevice`, `TomRelayTunnelHost`, `tomRelayClientLog` |
| `lib/src/recipient_proof.dart` | `TomRelayClaimRefused`, `TomRelayRecipientProof`, `tomRelayProofText`, `tomRelayProofToken`, `tomRelayAuthority`, `TomRelayHybridKeyProof` |
| `lib/src/tunnel_wire.dart` | `tomRelayTunnelOpen`, `tomRelayTunnelData`, `tomRelayTunnelClose`, `tomRelayTunnelNotRegistered`, `tomRelayTunnelRefused`, `tomRelayTunnelTooMany`, `tomRelayTunnelRegisterOp`, `tomRelayTunnelServerOp`, `tomRelayTunnelMux`, `tomRelayTunnelDemux` |

## Classes

### TomRelayFailure

Why a relay request failed, for an application to say in its own words.

Values: `unreachable`, `timeout`, `rateLimited`, `refused`, `tokenNeeded`, `addressNotServed`, `noPairingWaits`, `pairingFull`, `limitsReached`, `noNameplate`, `codeWithoutTicket`, `notALinkId`, `itemRefused`, `proofFailed`, `proofForeign`, `mailboxFailed`, `closed`, `broke`.

### TomRelayClientException

A relay request that failed.

#### Constructors

```dart
const TomRelayClientException(
  this.relay,
  this.message, {
  this.failure,
  this.params = const {},
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `relay` | property | The relay's address. |
| `message` | property | For people. |
| `failure` | property | Why, when known. |
| `params` | property | The details of `failure` (a nameplate, the relay's own words, ...). |
| `toString` | method (override) | Names the object for logs. |

### TomRelayUpgradeRefused

A WebSocket upgrade the relay answered with `status` instead of 101, and the relay's `message` (its JSON `error`), if any.

#### Constructors

```dart
const TomRelayUpgradeRefused(this.status, this.message, {this.retryAfter})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `status` | property | The HTTP status. |
| `retryAfter` | property | How long the relay asks to wait (a `429`), or null. |
| `message` | property | What the relay said. |
| `toString` | method (override) | Names the object for logs. |

### TomRelayChannelConnection

A pairing channel or link: binary frames both ways.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `nameplate` | getter | The nameplate (`<number><ticket>`) or link id. |
| `incoming` | getter | The frames the other side sent. |
| `joined` | getter | Completes when the first frame of the other side arrives. |
| `send` | method | Sends a binary frame. |
| `close` | method | Ends the channel. |

### TomRelayMailboxEntry

One waiting mailbox item, as a listing names it.

#### Constructors

```dart
const TomRelayMailboxEntry({
  required this.itemId,
  required this.size,
  this.received,
  this.expires,
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `itemId` | property | Its id. |
| `size` | property | Its size in bytes. |
| `received` | property | When it arrived. |
| `expires` | property | When it is deleted. |

### TomRelayRecipientKey

A mailbox's recipient as a client holds it: its mailbox id, the claim it posts for a proof challenge, and the key that opens the sealed proof.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `recipient` | getter | The mailbox (recipient id). |
| `claim` | getter | The claim posted to the challenge (the recipient's public key in the proof's text form). |
| `proofVersion` | getter | The first word of the proof texts this key's proof seals. |
| `openProof` | method | The proof text of the sealed challenge `sealed`. |

### TomRelayHybridRecipientKey

The recipient of the built-in proof (`TomRelayHybridKeyProof`): a hybrid (X-Wing) slot key pair.

#### Constructors

```dart
const TomRelayHybridRecipientKey(this.key)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `key` | property | The key pair. |
| `recipient` | getter (override) | The mailbox: the base32 SHA-256 of the key. |
| `claim` | getter (override) | The key in base64. |
| `proofVersion` | getter (override) | `tom-relay-proof-v1`. |
| `openProof` | method (override) | Opens the sealed proof with the key pair. |

### TomRelayClient

The client of the relay at `address` (`https://relay.example`, a path prefix allowed).

#### Constructors

```dart
TomRelayClient(
  this.address, {
  this.token,
  http.Client? httpClient,
  Future<WebSocket> Function(Uri url, Map<String, String> headers)? connect,
  TomRelayPacer? pacer,
  this.timeout = const Duration(seconds: 30),
}) : _http = httpClient ?? http.Client(),
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `address` | property | The relay's address. |
| `token` | property | The instance token, or null. |
| `timeout` | property | How long a request may take. |
| `pacer` | property | Where the requests wait for their turn. |
| `host` | method | Allocates a nameplate and opens the pairing channel under it; its `TomRelayChannelConnection.nameplate` (`<number><ticket>`) is what the other side joins. |
| `join` | method | Joins the pairing under `nameplate` (`<number><ticket>`). |
| `link` | method | Opens the link `linkId` (8–128 of `A-Z a-z 0-9 _ -`), with the instance token. |
| `put` | method | Leaves `bytes` for `recipient` as `itemId` until `expires`. |
| `list` | method | The items waiting for `me`. |
| `fetch` | method | The bytes of `itemId` for `me`. |
| `delete` | method | Deletes `itemId` for `me` (an item already gone is no failure). |
| `close` | method | Closes the HTTP client. |

### TomRelayBudgetSpent

The budget of `budgets` is spent until `until`: a request now would wait longer than `tomRelayLongestWait`.

#### Constructors

```dart
const TomRelayBudgetSpent(this.until)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `until` | property | When the next request may go. |
| `toString` | method (override) | Names the object for logs. |

### TomRelayPacer

The turns of the requests to one relay.

#### Constructors

```dart
TomRelayPacer({
  this.budgets = tomRelayClientBudgets,
  this.longestWait = tomRelayLongestWait,
  DateTime Function()? clock,
  Future<void> Function(Duration)? sleep,
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `of` | static method | The pacer of the relay at `address` in this process. |
| `budgets` | property | The budgets. |
| `longestWait` | property | The longest wait before `turn` refuses. |
| `turn` | method | Waits for this request's turn and counts it. |
| `waitOut` | method | A request the relay refused for its limits (`retryAfter`) is asked again once after waiting that long, when it is no longer than `longestWait`; true when it may be asked again. |

### TomRelayTunnelException

The handshake or the stream failed.

#### Constructors

```dart
const TomRelayTunnelException(this.message)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `message` | property | What failed. |
| `toString` | method (override) | Names the object for logs. |

### TomRelayTunnelSession

An end-to-end stream over a byte duplex: the handshake as the device (`connect`) or the server (`accept`), then plaintext both ways.

#### Constructors

```dart
TomRelayTunnelSession._(this._send, this._close)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `server` | property | The server id the handshake named. |
| `handshakeHash` | property | The handshake hash: unique to this session, bound to both keys. |
| `plaintext` | getter | The plaintext that arrives; it ends when the stream ends. |
| `connect` | static method | Opens the device's side over `incoming` / `send`: the handshake to the server's link key `serverKey`, its answer naming `server` (else it fails), under `protocolName`. |
| `accept` | static method | Opens the server's side over `incoming` / `send` with its link `key`, naming `server`, under `protocolName`. |
| `write` | method | Sends `bytes`, cut into messages of at most `tomRelayTunnelMaxPlaintext` bytes, in order. |
| `close` | method | Ends the stream. |

### TomRelayTunnelUnavailable

The server is not connected to the relay, or the relay refused the device's connection.

#### Constructors

```dart
const TomRelayTunnelUnavailable(this.message, {this.code})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `message` | property | For people. |
| `code` | property | The relay's close code. |
| `toString` | method (override) | Names the object for logs. |

### TomRelayTunnelDevice

A device's end-to-end stream to a server through a relay's tunnel.

#### Constructors

```dart
TomRelayTunnelDevice._(this.session, this.announcement, this._socket)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `connect` | static method | Connects to `server` through the relay at `relay`: the announcement read first (an unconnected server answers `TomRelayTunnelUnavailable`), the server's link key taken from it by `keyOf` (which verifies it, throwing when it does not hold), then the handshake under `protocolName`. |
| `session` | property | The end-to-end stream. |
| `announcement` | property | What the relay announced of the server. |
| `close` | method | Ends the stream and the connection. |

### TomRelayTunnelHost

A server's tunnel to its relay.

#### Constructors

```dart
TomRelayTunnelHost({
  required this.relay,
  required this.server,
  required this.key,
  required this.onStream,
  this.token,
  FutureOr<Map<String, Object?>> Function(String relayAddress)? registration,
  this.protocolName = tomRelayTunnelProtocolName,
  this.maxBackoff = const Duration(seconds: 60),
  this.pingInterval = const Duration(seconds: 30),
  Future<WebSocket> Function(Uri url, Map<String, String> headers)? connect,
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `forwardTo` | static method | A handler of `onStream` that carries each stream's plaintext to the TCP listener on the loopback `port`. |
| `relay` | property | The relay's address. |
| `server` | property | The server's id. |
| `key` | property | The server's static link key. |
| `token` | property | The instance token, or null. |
| `protocolName` | property | The Noise protocol name of the streams. |
| `maxBackoff` | property | The longest wait between two connection attempts. |
| `pingInterval` | property | How often the WebSocket pings the relay (keeps a reverse proxy's idle timeout from closing a quiet tunnel). |
| `onStream` | property | What a stream's plaintext goes to; it ends when the stream ends. |
| `connected` | getter | Whether the tunnel is registered now. |
| `onConnected` | getter | An event each time the tunnel (re)connects. |
| `start` | method | Starts keeping the tunnel open. |
| `stop` | method | Stops the tunnel. |
| `retryNow` | method | Connects again at once (after the relay came back, without the wait). |

### TomRelayClaimRefused

A claim the relay will not seal a proof to: it is no key of the proof's form, or it does not name the mailbox.

#### Constructors

```dart
const TomRelayClaimRefused(this.message)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `message` | property | For people. |
| `toString` | method (override) | Names the object for logs. |

### TomRelayRecipientProof

How a relay seals a recipient's proof.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `seal` | method | Seals `text` (the proof text, `tomRelayProofText`) to the key `claim` names, after checking that `claim` is the key of the mailbox `recipient`. |
| `version` | getter | The first word of the proof texts this proof seals. |

### TomRelayHybridKeyProof

The built-in proof: a recipient is an X-Wing (ML-KEM-768 + X25519) key, its mailbox the lower-case base32 SHA-256 of the key's 1,216 bytes (52 characters, `mailboxOf`), its claim the key in base64.

#### Constructors

```dart
const TomRelayHybridKeyProof()
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `proofVersion` | static property | The first word of its proof texts, and the envelope's context. |
| `version` | getter (override) | The first word of the proof texts it seals. |
| `mailboxOf` | static method | The mailbox (recipient id) of the public key `key`. |
| `claimOf` | static method | The claim a client posts for `key`: its bytes in base64. |
| `seal` | method (override) | Seals the proof text to the claimed key, after checking it names the mailbox. |
| `open` | static method | The proof text of `sealed`, opened with `key`. |

## Functions, Constants and Types

| Name | Kind | Description |
| --- | --- | --- |
| `tomRelayClientTicketLetters` | constant | The letters of a join ticket (as the relay hands them out). |
| `tomRelayWebSocket` | function | Opens the WebSocket `url` (`ws:` or `wss:`) with `headers`, doing the handshake itself so a refusal keeps its status and the relay's message (`TomRelayUpgradeRefused`); dart:io's `WebSocket.connect` keeps neither. |
| `TomRelayBudget` | typedef | One budget: at most `limit` requests within `window`. |
| `tomRelayClientBudgets` | constant | What a client spends on one relay: about half of the relay's per-address defaults (10 / second, 120 / minute, 2,000 / day). |
| `tomRelayLongestWait` | constant | The longest a request waits for its turn; a longer wait (the day's budget spent) is refused instead of holding the caller for hours. |
| `tomRelayRetryAfter` | function | The `Retry-After` header's delay in seconds, or null. |
| `tomRelayTunnelProtocolName` | constant | The Noise protocol name of the tunnel stream by default. |
| `tomRelayTunnelMaxFrame` | constant | The largest frame of the stream (its 4-byte length excluded). |
| `tomRelayTunnelMaxPlaintext` | constant | The largest plaintext of one transport message. |
| `tomRelayClientLog` | variable | Where the tunnel's ends report what they get past (a relay gone, a stream refused): `dart:developer`'s log under `tom_core_relay_client` unless replaced (a server sets its own logger). |
| `tomRelayTunnelRelayAddress` | function | The address a relay is named by in a registration: `scheme://authority` in lower case, without the default port. |
| `tomRelayProofText` | function | The proof text: `<version> <relay> <recipient> <token>`, the relay named by its authority as the client reached it (`tomRelayAuthority`). |
| `tomRelayProofToken` | function | The token of a proof `text` when it is a `version` proof naming the relay reached at the authority `relay` and the mailbox `recipient`, else null. |
| `tomRelayAuthority` | function | `authority` (`host[:port]`) as a proof names it: lower case, without the port 80 or 443. |
| `tomRelayTunnelOpen` | constant | A multiplexed message on the server's tunnel: a stream opened. |
| `tomRelayTunnelData` | constant | A multiplexed message: data of a stream. |
| `tomRelayTunnelClose` | constant | A multiplexed message: a stream closed. |
| `tomRelayTunnelNotRegistered` | constant | The close code of a device connection to a server not registered. |
| `tomRelayTunnelRefused` | constant | The close code of a registration refused. |
| `tomRelayTunnelTooMany` | constant | The close code of a device connection over the server's stream limit. |
| `tomRelayTunnelRegisterOp` | constant | The `op` of a server's registration. |
| `tomRelayTunnelServerOp` | constant | The `op` of the announcement a device receives first. |
| `tomRelayTunnelMux` | function | A multiplexed message of the server's tunnel: `type` (1 byte) \|\| `stream` (4 bytes big-endian) \|\| `bytes`. |
| `tomRelayTunnelDemux` | function | The parts of a multiplexed message, or null for one too short. |
