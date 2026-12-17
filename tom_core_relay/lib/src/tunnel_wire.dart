// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The reverse tunnel's messages, shared by the relay, the server behind it
/// and the devices.
///
/// A server with no inbound access keeps one WebSocket to the relay
/// (`/v1/tunnel/<server>/serve`). Its first message is a text frame, the
/// registration (`{"op": "tunnel.register", "server": ..., ...}`); after it
/// every message is binary and multiplexed: `type` (1 byte) || `stream`
/// (4 bytes big-endian) || bytes ([tomRelayTunnelMux]). A device connects to
/// `/v1/tunnel/<server>`; the relay first sends it the server's
/// announcement as a text frame (`{"op": "tunnel.server", "server": ...,
/// ...}`), then carries its binary frames as one stream of the server's
/// tunnel. The relay carries bytes only; the stream is end-to-end encrypted
/// between the device and the server (`TomRelayTunnelSession` in the client
/// library).
library;

import 'dart:typed_data';

/// A multiplexed message on the server's tunnel: a stream opened.
const int tomRelayTunnelOpen = 1;

/// A multiplexed message: data of a stream.
const int tomRelayTunnelData = 2;

/// A multiplexed message: a stream closed.
const int tomRelayTunnelClose = 3;

/// The close code of a device connection to a server not registered.
const int tomRelayTunnelNotRegistered = 4404;

/// The close code of a registration refused.
const int tomRelayTunnelRefused = 4401;

/// The close code of a device connection over the server's stream limit.
const int tomRelayTunnelTooMany = 4429;

/// The `op` of a server's registration.
const String tomRelayTunnelRegisterOp = 'tunnel.register';

/// The `op` of the announcement a device receives first.
const String tomRelayTunnelServerOp = 'tunnel.server';

/// A multiplexed message of the server's tunnel: [type] (1 byte) ||
/// [stream] (4 bytes big-endian) || [bytes].
Uint8List tomRelayTunnelMux(int type, int stream, [List<int>? bytes]) {
  final out = Uint8List(5 + (bytes?.length ?? 0));
  out[0] = type;
  ByteData.sublistView(out).setUint32(1, stream);
  if (bytes != null) out.setRange(5, out.length, bytes);
  return out;
}

/// The parts of a multiplexed message, or null for one too short.
({int type, int stream, Uint8List bytes})? tomRelayTunnelDemux(
  List<int> message,
) {
  if (message.length < 5) return null;
  final bytes = Uint8List.fromList(message);
  return (
    type: bytes[0],
    stream: ByteData.sublistView(bytes).getUint32(1),
    bytes: Uint8List.sublistView(bytes, 5),
  );
}
