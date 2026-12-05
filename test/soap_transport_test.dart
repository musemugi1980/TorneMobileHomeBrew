import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

void main() {
  test('SOAP calls send Connection: close (no pooled keep-alive reuse)',
      () async {
    Map<String, String>? seenHeaders;
    final client = MockClient((req) async {
      seenHeaders = req.headers;
      return http.Response(
        '<?xml version="1.0"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
        '<s:Body><u:X_GetStateVersatileResponse '
        'xmlns:u="urn:schemas-pixela.jp:service:X_AirTunerControl:1">'
        '<State>ok</State>'
        '</u:X_GetStateVersatileResponse></s:Body></s:Envelope>',
        200,
        headers: {'content-type': 'text/xml; charset="utf-8"'},
      );
    });
    final soap = SoapTransport(client: client);
    final resp = await soap.call(
      controlUrl: Uri.parse('http://192.0.2.1:49152/upnp/control/X'),
      serviceType: pixelaAirTunerControlServiceType,
      action: 'X_GetStateVersatile',
    );
    expect(resp.values['State'], 'ok');
    expect(seenHeaders?['Connection'] ?? seenHeaders?['connection'],
        'close');
  });
}
