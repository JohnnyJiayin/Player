import 'dart:async';
import 'dart:typed_data';

import 'package:bt_remote/models/gain_level.dart';
import 'package:bt_remote/protocol/frame.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_client.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:bt_remote/protocol/protocol_transport.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试里把超时缩短，不用真等 2 秒。
const shortTimeout = Duration(milliseconds: 150);

void main() {
  late SimulatedDsp dsp;
  late ProtocolClient client;

  ProtocolClient connect(SimulatedDsp d) => ProtocolClient(
        d,
        timeout: shortTimeout,
        busyRetryDelay: const Duration(milliseconds: 20),
      );

  setUp(() {
    dsp = SimulatedDsp();
    client = connect(dsp);
  });

  tearDown(() async {
    await client.close();
    dsp.dispose();
  });

  group('第 8 节：建立控制', () {
    test('新固件：识别为我方设备，读到序列号和当前状态', () async {
      final r = await client.handshake();
      expect(r, isA<HandshakeOk>());
      final ok = r as HandshakeOk;
      expect(ok.info.model, DeviceModel.forms);
      expect(ok.serial, 'BTP24050012');
      expect(ok.status.gain, GainLevel.mid);
      expect(ok.status.volume, 50);
      expect(ok.status.battery, 85);
      expect(dsp.received.map((f) => f.cmd),
          [Cmd.getDeviceInfo, Cmd.getSerial, Cmd.getState]);
    });

    test('旧固件（不回应答）→ 需要升级固件', () async {
      final legacy = SimulatedDsp(legacyFirmware: true);
      final c = connect(legacy);
      final r = await c.handshake();
      expect(r, isA<HandshakeNeedsFirmwareUpdate>());
      expect((r as HandshakeNeedsFirmwareUpdate).reason,
          FirmwareUpdateReason.noResponse);
      await c.close();
      legacy.dispose();
    });

    test('固件版本低于要求 → 需要升级固件，并带上读到的版本', () async {
      final r = await client.handshake(minFirmware: const FirmwareVersion(1, 2, 0));
      expect(r, isA<HandshakeNeedsFirmwareUpdate>());
      r as HandshakeNeedsFirmwareUpdate;
      expect(r.reason, FirmwareUpdateReason.firmwareTooOld);
      expect(r.info!.firmware, const FirmwareVersion(1, 0, 0));
    });

    test('设备只支持别的协议版本（回状态码 05）→ 需要升级固件', () async {
      final other = SimulatedDsp(protocolVersion: 0x02);
      final c = connect(other);
      final r = await c.handshake();
      expect((r as HandshakeNeedsFirmwareUpdate).reason,
          FirmwareUpdateReason.protocolUnsupported);
      await c.close();
      other.dispose();
    });

    test('型号不是我方的 → 不是我方设备（N-06）', () async {
      final foreign = SimulatedDsp(modelCode: 0x7E);
      final c = connect(foreign);
      expect(await c.handshake(), isA<HandshakeNotOurDevice>());
      await c.close();
      foreign.dispose();
    });
  });

  group('第 5 节：设置指令', () {
    test('SET_GAIN / SET_VOLUME / SET_MUTE 返回设备回传的值', () async {
      expect(await client.setGain(GainLevel.high),
          const GainResult(gain: GainLevel.high, volume: 50));
      expect(await client.setVolume(72), 72);
      expect(await client.setMute(true), isTrue);
      expect(dsp.status.isMuted, isTrue);
    });

    test('静音不改变音量，取消静音后音量不变（5.6）', () async {
      await client.setVolume(30);
      await client.setMute(true);
      await client.setMute(false);
      expect((await client.getState()).volume, 30);
    });

    test('音量越界在 App 端就拦下，不发给设备', () async {
      expect(() => client.setVolume(101), throwsRangeError);
      expect(() => client.setVolume(-1), throwsRangeError);
      expect(dsp.received, isEmpty);
    });

    test('Q4：97–100 原样回传用于显示，实际输出停在 96', () async {
      expect(await client.setVolume(96), 96);
      expect(dsp.effectiveVolume, 96);
      for (final v in [97, 98, 100]) {
        expect(await client.setVolume(v), v);
        expect(dsp.effectiveVolume, 96);
      }
      expect((await client.getState()).volume, 100);
      expect(await client.setVolume(37), 37);
      expect(dsp.effectiveVolume, 37);
    });

    test('Q2：每档各记一个音量，SET_GAIN 应答带回该档的音量', () async {
      await client.setVolume(20); // M 档
      expect((await client.setGain(GainLevel.high)).volume, 50);
      await client.setVolume(80); // H 档
      expect(await client.setGain(GainLevel.mid),
          const GainResult(gain: GainLevel.mid, volume: 20));
      expect((await client.getState()).volume, 20);
      expect((await client.setGain(GainLevel.high)).volume, 80);
    });

    test('Q2：设备按键切档，上报里带的是新档位的音量', () async {
      await client.setVolume(15); // M 档
      await client.setGain(GainLevel.low);
      final next = client.notifications.first;
      dsp.pressButtons(gain: GainLevel.mid);
      final n = await next as StateChanged;
      expect(n.state.gain, GainLevel.mid);
      expect(n.state.volume, 15);
    });

    test('连续发多条不等应答，按序号各自对上（7.2）', () async {
      final results = await Future.wait<Object>([
        client.setVolume(10),
        client.setGain(GainLevel.lo),
        client.setMute(true),
        client.getState(),
      ]);
      expect(results[0], 10);
      expect((results[1] as GainResult).gain, GainLevel.lo);
      expect(results[2], true);
      expect((results[3] as DeviceStatus).isMuted, isTrue);
      expect(dsp.received.map((f) => f.seq), [1, 2, 3, 4]);
    });
  });

  group('第 7 节：状态码与重发', () {
    test('设备忙（04）：200ms 后用原序号重发一次，成功', () async {
      dsp.injectStatus(ProtocolStatus.busy);
      expect(await client.setVolume(40), 40);
      expect(dsp.received.map((f) => f.seq), [1, 1]);
    });

    test('连续两次设备忙：只重发一次，然后报错', () async {
      dsp.injectStatus(ProtocolStatus.busy, times: 2);
      await expectLater(
        client.setVolume(40),
        throwsA(isA<ProtocolStatusException>()
            .having((e) => e.status, 'status', ProtocolStatus.busy)
            .having((e) => e.current, 'current', 50)),
      );
      expect(dsp.received, hasLength(2));
    });

    test('请求在传输中损坏：设备回 ERROR(03)，App 用原序号重发一次', () async {
      dsp.corruptNextRequest();
      expect(await client.setGain(GainLevel.low),
          const GainResult(gain: GainLevel.low, volume: 50));
      expect(dsp.corruptedCount, 1);
      expect(dsp.received.single.seq, 1);
    });

    test('参数超出范围（01）：异常里带设备当前值，供界面恢复', () async {
      dsp.injectStatus(ProtocolStatus.outOfRange);
      await expectLater(
        client.setGain(GainLevel.high),
        throwsA(isA<ProtocolStatusException>().having((e) => e.current,
            'current', const GainResult(gain: GainLevel.mid, volume: 50))),
      );
    });

    test('不支持的指令（02）', () async {
      final noMute = SimulatedDsp(unsupportedCommands: {Cmd.setMute});
      final c = connect(noMute);
      await expectLater(
        c.setMute(true),
        throwsA(isA<ProtocolStatusException>().having(
            (e) => e.status, 'status', ProtocolStatus.unsupportedCommand)),
      );
      await c.close();
      noMute.dispose();
    });

    test('应答在传输中损坏：App 丢弃，等到超时', () async {
      dsp.corruptNextReply();
      await expectLater(
          client.setVolume(40), throwsA(isA<ProtocolTimeoutException>()));
    });

    test('超时后才到的应答被忽略，不会被错配给下一条请求', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      await expectLater(c.setVolume(10), throwsA(isA<ProtocolTimeoutException>()));
      final second = c.setVolume(20);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent[0], [0, 10]); // 第 1 条迟到的应答（序号 01）
      t.reply(t.sent[1], [0, 20]); // 第 2 条的应答（序号 02）
      expect(await second, 20);
      await c.close();
    });
  });

  group('第 6 节：主动上报', () {
    test('设备按键 → NOTIFY_STATE', () async {
      final next = client.notifications.first;
      dsp.pressButtons(gain: GainLevel.lo, volume: 40);
      final n = await next as StateChanged;
      expect(n.state.gain, GainLevel.lo);
      expect(n.state.volume, 40);
    });

    test('电量变化 → NOTIFY_BATTERY，FF 解成未知', () async {
      final events = client.notifications.take(2).toList();
      dsp.reportBattery(30, charging: true);
      dsp.reportBattery(null);
      final list = await events;
      expect((list[0] as BatteryChanged).battery, 30);
      expect((list[0] as BatteryChanged).isCharging, isTrue);
      expect((list[1] as BatteryChanged).battery, isNull);
    });

    test('上报不会被当成应答', () async {
      final pending = client.setVolume(66);
      dsp.pressButtons(volume: 10);
      expect(await pending, 66);
    });
  });

  group('序号与连接', () {
    test('序号 01–FF 循环，跳过 00', () async {
      final t = _EchoTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      for (var i = 0; i < 256; i++) {
        await c.setVolume(1);
      }
      final seqs = t.sent.map((f) => f.seq).toList();
      expect(seqs.first, 1);
      expect(seqs[254], 0xFF);
      expect(seqs[255], 1);
      expect(seqs, isNot(contains(0)));
      await c.close();
    });

    test('断开后：等待中的请求结束，新请求报 ProtocolClosedException', () async {
      final slow = SimulatedDsp(responseDelay: const Duration(milliseconds: 100));
      final c = connect(slow);
      final pending = c.getState();
      await slow.disconnect();
      await expectLater(pending, throwsA(isA<ProtocolClosedException>()));
      expect(c.isClosed, isTrue);
      await expectLater(c.getState(), throwsA(isA<ProtocolClosedException>()));
    });
  });
}

/// 每收到一帧就立即回一个成功应答（数据原样带回），用来测序号分配。
class _EchoTransport implements ProtocolTransport {
  final _controller = StreamController<Uint8List>.broadcast(sync: true);
  final List<Frame> sent = [];

  @override
  Stream<Uint8List> get incoming => _controller.stream;

  @override
  Future<void> write(Uint8List bytes) async {
    final f = Frame.decode(bytes);
    sent.add(f);
    scheduleMicrotask(() => _controller.add(Frame(
          seq: f.seq,
          cmd: Cmd.responseOf(f.cmd),
          payload: [0, ...f.payload],
        ).encode()));
  }
}

/// 由测试手动决定什么时候、回什么应答。
class _ManualTransport implements ProtocolTransport {
  final _controller = StreamController<Uint8List>.broadcast(sync: true);
  final List<Frame> sent = [];

  @override
  Stream<Uint8List> get incoming => _controller.stream;

  @override
  Future<void> write(Uint8List bytes) async => sent.add(Frame.decode(bytes));

  void reply(Frame request, List<int> payload) => _controller.add(Frame(
        seq: request.seq,
        cmd: Cmd.responseOf(request.cmd),
        payload: payload,
      ).encode());
}
