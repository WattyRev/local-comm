import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/self_signed_cert.dart';

void main() {
  test('sha256 matches known vectors', () {
    String hex(List<int> bytes) =>
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(
      hex(sha256(utf8.encode('abc'))),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(
      hex(sha256(const [])),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    expect(
      hex(sha256(utf8.encode('a' * 1000000))),
      'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
    );
  });

  test('generated cert serves HTTPS through bindSecure', () async {
    final cert = generateSelfSignedCert(ipAddresses: ['127.0.0.1']);
    expect(cert.certificatePem, contains('-----BEGIN CERTIFICATE-----'));
    expect(cert.keyPem, contains('-----BEGIN PRIVATE KEY-----'));

    final dir = await Directory.systemTemp.createTemp('cert_test');
    addTearDown(() => dir.delete(recursive: true));
    final certFile = File('${dir.path}/cert.pem')
      ..writeAsStringSync(cert.certificatePem);
    final keyFile = File('${dir.path}/key.pem')
      ..writeAsStringSync(cert.keyPem);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChain(certFile.path)
        ..usePrivateKey(keyFile.path),
    );
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('ok');
      await request.response.close();
    });

    final client = HttpClient()
      ..badCertificateCallback = (_, _, _) => true;
    addTearDown(client.close);
    final request = await client.getUrl(
      Uri.parse('https://127.0.0.1:${server.port}/'),
    );
    final response = await request.close();
    expect(response.statusCode, HttpStatus.ok);
    expect(await utf8.decodeStream(response), 'ok');
  });
}
