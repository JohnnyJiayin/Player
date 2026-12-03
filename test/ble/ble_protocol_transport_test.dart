import 'dart:typed_data';

import 'package:bt_remote/ble/ble_central.dart';
import 'package:bt_remote/ble/ble_protocol_transport.dart';
import 'package:bt_remote/ble/ble_uuids.dart';
import 'package:bt_remote/models/gain_level.dart';
import 'package:bt_remote/protocol/protocol_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_ble_central.dart';

const ids = BleServiceIds(service: 'svc', rx: 'rx', tx: 'tx');

void main() {
  late FakeBleCentral central;

  setUp(() => central = FakeBleCentral());
  tearDown(() => central.dispose());

  test('UUID 没到之前读取会抛错，提示见 #2 Q8', () {
    expect(() => BleUuids.service, throwsA(isA<UnimplementedError>()));
    expect(() => BleServiceIds.transparent(),
        throwsA(isA<UnimplementedError>().having((e) => e.message, 'message', contains('#2 Q8'))));
  });

  test('建立连接：连接 → 发现服务 → 先订阅并打开 TX 通知，之后才写 RX', () async {
    final t = await BleProtocolTransport.open(central, 'dev-1', ids: ids);
    final client = ProtocolClient(t, timeout: const Duration(milliseconds: 300));
    await client.getDeviceInfo();

    expect(central.calls.take(4), ['connect', 'discover', 'listen:tx', 'notify:tx:true']);
    final firstWrite = central.calls.indexOf('write:rx');
    expect(firstWrite, greaterThan(central.calls.indexOf('notify:tx:true')));
    await client.close();
    await t.close();
  });

  test('通过 BLE 透传的数据能被 ProtocolClient 正确解析（握手 + 控制）', () async {
    final t = await BleProtocolTransport.open(central, 'dev-1', ids: ids);
    final client = ProtocolClient(t, timeout: const Duration(milliseconds: 300));

    final r = await client.handshake();
    expect(r, isA<HandshakeOk>());
    expect((r as HandshakeOk).serial, central.dsp.serial);

    final gain = await client.setGain(GainLevel.high);
    expect(gain.gain, GainLevel.high);
    expect(await client.setVolume(30), central.dsp.status.volume);
    expect(await client.setMute(true), isTrue);
    await client.close();
    await t.close();
  });

  test('设备断开后：incoming 结束，再写抛 BleDisconnectedException', () async {
    final t = await BleProtocolTransport.open(central, 'dev-1', ids: ids);
    var done = false;
    t.incoming.listen((_) {}, onDone: () => done = true);

    central.dropConnection('dev-1');
    await Future<void>.delayed(Duration.zero);
    expect(t.isConnected, isFalse);
    expect(done, isTrue);
    await expectLater(t.write(Uint8List.fromList([1, 2, 3])), throwsA(isA<BleDisconnectedException>()));
    expect(central.calls.where((c) => c.startsWith('write')), isEmpty, reason: '断开后不再真的去写');
  });

  test('断开后 ProtocolClient 跟着关闭，未完成的请求报错', () async {
    final t = await BleProtocolTransport.open(central, 'dev-1', ids: ids);
    final client = ProtocolClient(t, timeout: const Duration(milliseconds: 300));
    central.dropConnection('dev-1');
    await Future<void>.delayed(Duration.zero);
    expect(client.isClosed, isTrue);
    await expectLater(client.getState(), throwsA(anything));
  });

  test('连接失败：抛出错误，不留半开的连接', () async {
    central.connectError = const BleException('连接超时');
    await expectLater(
      BleProtocolTransport.open(central, 'dev-1', ids: ids),
      throwsA(isA<BleException>().having((e) => e.message, 'message', '连接超时')),
    );
    expect(central.calls, ['connect']);
  });

  test('主动关闭：断开设备', () async {
    final t = await BleProtocolTransport.open(central, 'dev-1', ids: ids);
    await t.close();
    expect(central.calls.last, 'disconnect');
    expect(t.isConnected, isFalse);
  });
}
