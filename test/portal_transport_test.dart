@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nutdart/src/portal/portal_transport.dart';

/// A portal that shows a dialog which nobody answers.
class _PendingPortal extends DBusObject {
  _PendingPortal(this.owner) : super(DBusObjectPath(portalPath));
  final DBusClient owner;
  final shown = Completer<void>();
  final closed = <String>[];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    final options = call.values.last.asStringVariantDict();
    final sender = call.sender!.substring(1).replaceAll('.', '_');
    final path = DBusObjectPath(
      '$portalPath/request/$sender/${options['handle_token']!.asString()}',
    );
    await owner.registerObject(_Request(path, closed));
    shown.complete();
    return DBusMethodSuccessResponse([path]);
  }
}

class _Request extends DBusObject {
  _Request(super.path, this.closed);
  final List<String> closed;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    closed.add('${call.interface}.${call.name}');
    return DBusMethodSuccessResponse();
  }
}

void main() {
  test('cancelling a pending request closes its dialog', () async {
    final directory = await Directory.systemTemp.createTemp('nutdart');
    addTearDown(() => directory.delete(recursive: true));
    final server = DBusServer();
    addTearDown(server.close);
    final address = await server.listenAddress(
      DBusAddress.unix(path: '${directory.path}/bus'),
    );
    final desktop = DBusClient(address);
    addTearDown(desktop.close);
    final portal = _PendingPortal(desktop);
    await desktop.registerObject(portal);
    await desktop.requestName(portalName);
    final transport = DBusPortalTransport(client: DBusClient(address));
    addTearDown(transport.close);

    final cancel = Completer<void>();
    final request = expectLater(
      transport.request(
        'RemoteDesktop',
        'Start',
        [],
        {},
        cancel: cancel.future,
      ),
      throwsA(isA<PortalRequestCancelled>()),
    );
    await portal.shown.future;
    expect(portal.closed, isEmpty);
    cancel.complete();
    await request;
    expect(portal.closed, ['org.freedesktop.portal.Request.Close']);
  }, timeout: const Timeout(Duration(seconds: 20)));
}
