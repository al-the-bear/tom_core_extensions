// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's credentials as `tom_core_server` request authenticators
/// (`TomRequestAuthenticators`): each resolves the principal before the
/// handler, so the endpoints declare the roles they need (`@TomRoleAccess`),
/// and refuses a credential that is its but does not hold with the relay's
/// `{"error": ...}`.
///
/// | Credential | Requests | Principal | Role |
/// | --- | --- | --- | --- |
/// | `Authorization: Bearer <instance token>` | `PUT /v1/mailbox/...` | `instance:<name>` (open mode without a token: `address:<address>`) | [TomRelayRoles.instance] |
/// | `Authorization: Bearer <recipient proof>` | `GET`, `DELETE /v1/mailbox/<recipient>...` | `recipient:<recipient>` | [TomRelayRoles.recipient] |
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'relay_config.dart';
import 'relay_limits.dart';
import 'relay_state.dart';

/// The roles the relay's authenticators give and its endpoints need.
abstract final class TomRelayRoles {
  /// A sender with an instance token (or anyone, in open mode).
  static const String instance = 'relay-instance';

  /// A mailbox's recipient (its proof).
  static const String recipient = 'relay-recipient';
}

/// The principal of the current request (resolved by the authenticators).
TomPrincipal? tomRelayPrincipal() => getFromCurrentZone<TomPrincipal>();

TomRequestAuthenticated _authenticated(String user, List<String> roles) =>
    TomRequestAuthenticated(
      TomPrincipal(
        authenticated: true,
        user: TomUser(id: user, username: user),
        aci: TomAccessControlInformation(roles: roles),
      ),
    );

/// A refusal answered with the relay's `{"error": message}`.
TomRequestAuthenticationRefused _refusal(int status, String message) =>
    TomRequestAuthenticationRefused(
      status: status,
      errorKey: 'relay',
      message: message,
      body: {'error': message},
      headers: const {'content-type': 'application/json'},
    );

/// The relay's instance tokens on mailbox puts.
final class TomRelayInstanceTokenAuthenticator extends TomRequestAuthenticator {
  /// The authenticator of [state]'s instance tokens.
  const TomRelayInstanceTokenAuthenticator(this.state);

  /// The running relay.
  final TomRelayState state;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'bearer';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    if (request.method != 'PUT' ||
        !request.requestedUri.path.startsWith('/v1/mailbox/')) {
      return null;
    }
    final token = state.tokenOf(request);
    if (token != null) {
      return _authenticated('instance:$token', const [TomRelayRoles.instance]);
    }
    if (state.config.mode == TomRelayMode.open) {
      return _authenticated('address:${state.addressOf(request)}', const [
        TomRelayRoles.instance,
      ]);
    }
    return _refusal(
      401,
      'this relay accepts mailbox items only from holders of an instance '
      'token: add the token to the relay in the client\'s relay settings '
      '(the operator sets the tokens under relay.tokens, or relay.mode: '
      'open)',
    );
  }

  /// The instance token's name of [principal], or null (open mode).
  static String? tokenOf(TomPrincipal? principal) {
    final user = principal?.username ?? '';
    return user.startsWith('instance:') ? user.substring(9) : null;
  }
}

/// A recipient's proof on mailbox reads (a token good for one request).
final class TomRelayRecipientProofAuthenticator
    extends TomRequestAuthenticator {
  /// The authenticator of [state]'s proofs.
  const TomRelayRecipientProofAuthenticator(this.state);

  /// The running relay.
  final TomRelayState state;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'bearer';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    if (request.method != 'GET' && request.method != 'DELETE') return null;
    final segments = request.requestedUri.pathSegments;
    if (segments.length < 3 ||
        segments.length > 4 ||
        segments[0] != 'v1' ||
        segments[1] != 'mailbox') {
      return null;
    }
    final recipient = segments[2];
    if (!state.mailbox.isRecipient(recipient)) {
      return _refusal(400, 'not a recipient id');
    }
    if (!state.proofs.verify(recipient, tomRelayBearerOf(request))) {
      return _refusal(
        401,
        'the mailbox needs the recipient\'s proof: POST '
        '/v1/mailbox/<recipient>/challenge, then the opened token as '
        'Authorization: Bearer (a token is good for one request)',
      );
    }
    return _authenticated('recipient:$recipient', const [
      TomRelayRoles.recipient,
    ]);
  }

  /// The recipient [principal] proved, or null.
  static String? recipientOf(TomPrincipal? principal) {
    final user = principal?.username ?? '';
    return user.startsWith('recipient:') ? user.substring(10) : null;
  }
}

/// The relay's authenticators, in the order the server asks them.
List<TomRequestAuthenticator> tomRelayAuthenticators(TomRelayState state) => [
  TomRelayInstanceTokenAuthenticator(state),
  TomRelayRecipientProofAuthenticator(state),
];
