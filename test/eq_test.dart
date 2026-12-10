import 'dart:async';
import 'dart:typed_data';

import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/eq_settings.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/protocol/frame.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_client.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:bt_remote/protocol/protocol_transport.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EqSettings', () {
    test('吸附到 1 dB，限制在 ±12 dB', () {
      expect(EqSettings.snap(3.4), 3.0);
      expect(EqSettings.snap(3.6), 4.0);
      expect(EqSettings.snap(-20), -12);
      expect(EqSettings.snap(99), 12);
      expect(EqSettings.flat.withBand(2, 1.3).bands[2], 1.0);
    });

    test('显示文字', () {
      expect(EqSettings.formatDb(0), '0 dB');
      expect(EqSettings.formatDb(3), '+3 dB');
      expect(EqSettings.formatDb(-6), '-6 dB');
      expect(EqSettings.frequencyLabel(31), '31');
      expect(EqSettings.frequencyLabel(1000), '1K');
      expect(EqSettings.frequencyLabel(16000), '16K');
    });

    test('套用一个频点；找出改过的频点', () {
      final eq = EqSettings.flat.withPoint(const EqPoint(9, -12)).withPoint(const EqPoint(0, 6));
      expect(eq.bands, [6, 0, 0, 0, 0, 0, 0, 0, 0, -12]);
      expect(eq.isFlat, isFalse);
      expect(eq.changedBands(EqSettings.flat), [0, 9]);
      expect(EqSettings.flat.changedBands(EqSettings.flat), isEmpty);
    });
  });

  group('EqCodec（协议 5.9）', () {
    test('2 字节：频点 00–09，增益 00–18 对应 -12–+12 dB，0C = 0 dB', () {
      expect(EqCodec.encodePoint(const EqPoint(0, -12)), [0x00, 0x00]);
      expect(EqCodec.encodePoint(const EqPoint(5, 0)), [0x05, 0x0C]);
      expect(EqCodec.encodePoint(const EqPoint(9, 12)), [0x09, 0x18]);
      expect(EqCodec.decodePoint([0x03, 0x07]), const EqPoint(3, -5));
      for (var code = 0; code <= 0x18; code++) {
        expect(EqCodec.encodePoint(EqCodec.decodePoint([1, code])), [1, code]);
      }
    });

    test('频点超出 00–09、增益超出 00–18、长度不对：解码失败', () {
      expect(() => EqCodec.decodePoint([0x0A, 0x0C]), throwsFormatException);
      expect(() => EqCodec.decodePoint([0x00, 0x19]), throwsFormatException);
      expect(() => EqCodec.decodePoint([0x00]), throwsFormatException);
      expect(() => EqCodec.decodePoint([0x00, 0x0C, 0x00]), throwsFormatException);
    });

    test('没有 GET_EQ / NOTIFY_EQ：04、41 是预留的', () {
      expect(Cmd.isNotify(0x41), isFalse);
      expect(Cmd.name(0x04), '0x04');
    });
  });

  group('ProtocolClient + 模拟设备', () {
    late SimulatedDsp dsp;
    late ProtocolClient client;

    ProtocolClient connect(SimulatedDsp d) =>
        ProtocolClient(d, timeout: const Duration(milliseconds: 150));

    tearDown(() async {
      await client.close();
      dsp.dispose();
    });

    test('SET_EQ 只改一个频点，其他状态不变；GET_STATE 不带 EQ', () async {
      dsp = SimulatedDsp();
      client = connect(dsp);
      final before = await client.getState();
      expect(await client.setEq(const EqPoint(2, 6)), const EqPoint(2, 6));
      expect(dsp.received.last.payload, [0x02, 0x12]);
      expect(dsp.eq.bands[2], 6);
      expect(await client.getState(), before);
    });

    test('握手只发 GET_DEVICE_INFO、GET_STATE，不读 EQ（EQ 由 App 保存）', () async {
      dsp = SimulatedDsp();
      client = connect(dsp);
      expect(await client.handshake(), isA<HandshakeOk>());
      expect(dsp.received.map((f) => f.cmd), [Cmd.getDeviceInfo, Cmd.getState]);
    });

    test('频点、增益超出范围：设备回 01 和最近一次设置的频点、增益；App 编码时就拦住', () async {
      dsp = SimulatedDsp();
      client = connect(dsp);
      await client.setEq(const EqPoint(1, 3));
      for (final bad in [
        [0x0A, 0x0C],
        [0x00, 0x19],
      ]) {
        final reply = dsp.incoming.map(Frame.decode).first;
        await dsp.write(Frame(seq: 0x30, cmd: Cmd.setEq, payload: bad).encode());
        expect((await reply).payload, [ProtocolStatus.outOfRange.code, 0x01, 0x0F]);
      }
      expect(dsp.eq.bands[1], 3);
      expect(() => EqCodec.encodePoint(const EqPoint(10, 0)), throwsFormatException);
    });

    test('SET_EQ 应答只有状态码（不带 EQ）：成功按请求的值算；失败没有当前值', () async {
      final t = _StatusOnlyTransport();
      final c = ProtocolClient(t, timeout: const Duration(milliseconds: 150));
      expect(await c.setEq(const EqPoint(3, -4)), const EqPoint(3, -4));
      t.status = ProtocolStatus.outOfRange.code;
      await expectLater(
        c.setEq(const EqPoint(3, 5)),
        throwsA(isA<ProtocolStatusException>()
            .having((e) => e.status, 'status', ProtocolStatus.outOfRange)
            .having((e) => e.current, 'current', isNull)),
      );
      await c.close();
    });

    test('不支持 EQ 的固件回 02', () async {
      dsp = SimulatedDsp(unsupportedCommands: {Cmd.setEq});
      client = connect(dsp);
      await expectLater(
        client.setEq(const EqPoint(0, 1)),
        throwsA(isA<ProtocolStatusException>()
            .having((e) => e.status, 'status', ProtocolStatus.unsupportedCommand)),
      );
    });
  });

  group('DeviceViewModel 的 EQ', () {
    testWidgets('拖动频点：圆点跟手，每 100ms 最多下发一次 SET_EQ（只带这个频点），松手发最终值',
        (tester) async {
      final service = MockDeviceService(responseDelay: const Duration(milliseconds: 50));
      final vm = DeviceViewModel(service);

      final received = <EqSettings>[];
      service.stateStream.listen((s) => received.add(s.eq!));

      vm.onEqChangeStart();
      vm.onEqBandChanged(3, 1);
      vm.onEqBandChanged(3, 2);
      vm.onEqBandChanged(3, 3);
      expect(vm.eq!.bands[3], 3, reason: '跟手');

      await tester.pump(const Duration(milliseconds: 60));
      expect(received.map((e) => e.bands[3]), [1], reason: '第一次立即发，其余排队');

      await tester.pump(const Duration(milliseconds: 100));
      expect(received.map((e) => e.bands[3]), [1, 3], reason: '节流窗口结束时补发最新值');

      vm.onEqBandChanged(3, 5);
      vm.onEqChangeEnd();
      await tester.pump(const Duration(milliseconds: 60));
      expect(received.last.bands[3], 5);
      expect(vm.state.eq!.bands[3], 5);
      expect(vm.state.eq!.changedBands(EqSettings.flat), [3], reason: '其他频点没动');

      await tester.pump(const Duration(seconds: 1));
      expect(vm.eq!.bands[3], 5);

      vm.dispose();
      service.dispose();
    });

    testWidgets('重置：每个不是 0 dB 的频点各发一条，全部回到 0 dB', (tester) async {
      final service = MockDeviceService(responseDelay: Duration.zero);
      final vm = DeviceViewModel(service);
      for (final (band, db) in [(0, 6.0), (4, -3.0), (9, 12.0)]) {
        vm.onEqChangeStart();
        vm.onEqBandChanged(band, db);
        vm.onEqChangeEnd();
        await tester.pump(Duration.zero);
      }
      expect(vm.state.eq!.changedBands(EqSettings.flat), [0, 4, 9]);

      var updates = 0;
      service.stateStream.listen((_) => updates++);
      vm.resetEq();
      await tester.pump(Duration.zero);
      expect(vm.state.eq, EqSettings.flat);
      expect(updates, 3, reason: '3 个频点各一条 SET_EQ');

      vm.dispose();
      service.dispose();
    });

    testWidgets('不知道设备有没有 EQ：不下发', (tester) async {
      final service = MockDeviceService(
        responseDelay: Duration.zero,
        states: {
          MockDeviceService.defaultDevices.first.id:
              const DeviceState(gain: Gain.mid, volume: 50, isMuted: false),
        },
      );
      final vm = DeviceViewModel(service);
      expect(vm.supportsEq, isFalse);
      expect(vm.eq, isNull);
      vm.onEqChangeStart();
      vm.onEqBandChanged(0, 6);
      vm.onEqChangeEnd();
      await tester.pump(Duration.zero);
      expect(vm.state.eq, isNull);
      vm.dispose();
      service.dispose();
    });
  });
}

/// 只回状态码的设备（SET_EQ 应答不带 EQ）。
class _StatusOnlyTransport implements ProtocolTransport {
  final _controller = StreamController<Uint8List>.broadcast(sync: true);
  int status = 0;

  @override
  Stream<Uint8List> get incoming => _controller.stream;

  @override
  Future<void> write(Uint8List bytes) async {
    final f = Frame.decode(bytes);
    scheduleMicrotask(() => _controller.add(
        Frame(seq: 0, cmd: Cmd.responseOf(f.cmd), payload: [status]).encode()));
  }
}
