import 'dart:async';
import 'dart:typed_data';

import 'package:bt_remote/models/digital_filter.dart';
import 'package:bt_remote/models/eq_settings.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/models/work_mode.dart';
import 'package:bt_remote/protocol/frame.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_client.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:bt_remote/protocol/protocol_transport.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试里把超时缩短，不用真等 2 秒。
const shortTimeout = Duration(milliseconds: 150);

Future<void> until(bool Function() condition, {String? reason}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail(reason ?? '等了 3 秒条件还没成立');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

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
    test('新固件：识别为我方设备，读到当前状态；不再读序列号', () async {
      final r = await client.handshake();
      expect(r, isA<HandshakeOk>());
      final ok = r as HandshakeOk;
      expect(ok.info.model, DeviceModel.forms);
      expect(ok.status, const DeviceStatus(gain: Gain.mid, volume: 32, isMuted: false));
      expect(dsp.received.map((f) => f.cmd), [Cmd.getDeviceInfo, Cmd.getState]);
    });

    test('GET_DEVICE_INFO 带回设备当前的工作模式（5.1）', () async {
      final bt = SimulatedDsp(
        initial: const DeviceStatus(
          gain: Gain.mid,
          volume: 32,
          isMuted: false,
          workMode: WorkMode.bluetooth,
        ),
      );
      final c = connect(bt);
      final info = await c.getDeviceInfo();
      expect(info.workMode, WorkMode.bluetooth);
      expect(info.protocolVersion, Protocol.version);
      expect(info.model, DeviceModel.forms);
      await c.close();
      bt.dispose();
    });

    test('旧固件（不回应答）→ 检验不通过（调用方断开蓝牙、提示请连接 Forms），不提示升级固件', () async {
      final legacy = SimulatedDsp(legacyFirmware: true);
      final c = connect(legacy);
      final r = await c.handshake();
      expect(r, isA<HandshakeCheckFailed>());
      expect((r as HandshakeCheckFailed).cause, isA<ProtocolTimeoutException>());
      await c.close();
      legacy.dispose();
    });

    test('设备只支持别的协议版本（回状态码 05）→ 检验不通过，不提示升级固件', () async {
      final other = SimulatedDsp(protocolVersion: 0x02);
      final c = connect(other);
      final r = await c.handshake() as HandshakeCheckFailed;
      expect(r.cause, isA<ProtocolStatusException>()
          .having((e) => e.status, 'status', ProtocolStatus.unsupportedVersion));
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
      expect(await client.setGain(Gain.high), Gain.high);
      expect(await client.setVolume(12), 12);
      expect(await client.setMute(true), isTrue);
      expect(dsp.status, const DeviceStatus(gain: Gain.high, volume: 12, isMuted: true));
    });

    test('GET_STATE 读到全部字段（C-01）', () async {
      dsp.pressButtons(
          gain: Gain.low,
          lineOut: true,
          volume: 3,
          muted: true,
          workMode: WorkMode.bluetooth,
          filter: DigitalFilter.slowRollOff);
      dsp.setLowBattery(true);
      expect(
        await client.getState(),
        const DeviceStatus(
          gain: Gain.low,
          volume: 3,
          isMuted: true,
          workMode: WorkMode.bluetooth,
          isLineOut: true,
          filter: DigitalFilter.slowRollOff,
          isLowBattery: true,
        ),
      );
    });

    test('SET_FILTER：6 种都能设，返回设备回传的值，其他状态不变（5.10）', () async {
      final before = dsp.status;
      for (final filter in DigitalFilter.values) {
        expect(await client.setFilter(filter), filter);
        expect(dsp.received.last.cmd, Cmd.setFilter);
        expect(dsp.received.last.payload, [FilterCodec.encode(filter)]);
        expect(dsp.status, before.copyWith(filter: filter));
      }
    });

    test('SET_FILTER 被拒：异常里带设备当前的滤波器；固件不支持时回 02', () async {
      await client.setFilter(DigitalFilter.superSlowRollOff);
      dsp.injectStatus(ProtocolStatus.outOfRange);
      await expectLater(
          client.setFilter(DigitalFilter.slowRollOff),
          throwsA(isA<ProtocolStatusException>()
              .having((e) => e.status, 'status', ProtocolStatus.outOfRange)
              .having((e) => e.current, 'current', DigitalFilter.superSlowRollOff)));

      final old = SimulatedDsp(unsupportedCommands: {Cmd.setFilter});
      final c = connect(old);
      await expectLater(
          c.setFilter(DigitalFilter.slowRollOff),
          throwsA(isA<ProtocolStatusException>()
              .having((e) => e.status, 'status', ProtocolStatus.unsupportedCommand)));
      await c.close();
      old.dispose();
    });

    test('设备音量键每次 ±4，到 0 / 64 为止（第 5 节）', () async {
      await client.setVolume(60);
      dsp.pressVolumeKey(up: true);
      expect((await client.getState()).volume, 64);
      dsp.pressVolumeKey(up: true);
      expect((await client.getState()).volume, 64);
      dsp.pressVolumeKey(up: false);
      expect((await client.getState()).volume, 60);
      await client.setVolume(2);
      dsp.pressVolumeKey(up: false);
      expect((await client.getState()).volume, 0);
    });

    test('静音不改变音量，取消静音后音量不变（5.5）', () async {
      await client.setVolume(5);
      await client.setMute(true);
      await client.setMute(false);
      expect((await client.getState()).volume, 5);
    });

    test('音量 0–64：两端都能设，越界在 App 端就拦下，不发给设备', () async {
      expect(await client.setVolume(0), 0);
      expect(await client.setVolume(64), 64);
      dsp.received.clear();
      expect(() => client.setVolume(65), throwsRangeError);
      expect(() => client.setVolume(-1), throwsRangeError);
      expect(dsp.received, isEmpty);
    });

    test('设备回 01（参数超出范围）：异常里带回当前音量', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      final pending = c.setVolume(16);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent.single, [ProtocolStatus.outOfRange.code, 9]);
      await expectLater(
        pending,
        throwsA(isA<ProtocolStatusException>()
            .having((e) => e.status, 'status', ProtocolStatus.outOfRange)
            .having((e) => e.current, 'current', 9)),
      );
      await c.close();
    });

    test('Q2：增益和音量互相独立，切换增益或 LO 不改变音量', () async {
      await client.setVolume(11);
      for (final g in [Gain.low, Gain.high, Gain.mid]) {
        expect(await client.setGain(g), g);
        expect((await client.getState()).volume, 11);
      }
      await client.setLoMode(true);
      expect((await client.getState()).volume, 11);
    });

    test('SET_GAIN 请求的字节：L=00 M=01 H=02', () async {
      for (final g in Gain.values) {
        await client.setGain(g);
      }
      expect(dsp.received.where((f) => f.cmd == Cmd.setGain).map((f) => f.payload.single),
          [0x00, 0x01, 0x02]);
    });

    test('SET_WORK_MODE（13）：设备切换后重启，不等应答；重连后读到新的工作模式，其他字段不变', () async {
      await client.setGain(Gain.high);
      await client.setVolume(40);
      await client.setMute(true);
      final before = await client.getState();

      final watch = Stopwatch()..start();
      expect(await client.setWorkMode(WorkMode.bluetooth), WorkMode.bluetooth);
      expect(watch.elapsed, lessThan(shortTimeout), reason: '发出去就返回，不等应答');

      // 设备重启：蓝牙断开，这个客户端作废。
      await until(() => client.isClosed);
      expect(dsp.isConnected, isFalse);
      expect(dsp.status, before.copyWith(workMode: WorkMode.bluetooth));

      dsp.reconnect();
      final again = connect(dsp);
      final r = await again.handshake() as HandshakeOk;
      expect(r.info.workMode, WorkMode.bluetooth);
      expect(r.status, before.copyWith(workMode: WorkMode.bluetooth));
      await again.close();

      final sent = dsp.received.where((f) => f.cmd == 0x13).toList();
      expect(sent.map((f) => f.payload.toList()), [
        [0x01],
      ]);
    });

    test('SET_WORK_MODE：设备没重启、回了应答（如拒绝）也不检验，不影响后面的指令', () async {
      dsp.injectStatus(ProtocolStatus.busy);
      expect(await client.setWorkMode(WorkMode.bluetooth), WorkMode.bluetooth);
      expect(await client.getState(), const DeviceStatus(gain: Gain.mid, volume: 32, isMuted: false));
      expect(client.isClosed, isFalse);
      expect(dsp.received.map((f) => f.cmd), [Cmd.setWorkMode, Cmd.getState],
          reason: '不重发 SET_WORK_MODE');
    });

    test('SET_LO_MODE（14）：切到 LO 再回增益模式；gain 保留原档位，其他字段不变', () async {
      await client.setGain(Gain.high);
      await client.setVolume(20);
      final before = await client.getState();

      expect(await client.setLoMode(true), isTrue);
      expect(await client.getState(), before.copyWith(isLineOut: true));
      expect(await client.setLoMode(false), isFalse);
      expect(await client.getState(), before);

      final sent = dsp.received.where((f) => f.cmd == 0x14).toList();
      expect(sent.map((f) => f.payload.toList()), [
        [0x01],
        [0x00],
      ]);
    });

    test('SET_GAIN 03（v0.3 的 LO）：设备回 01，异常里带当前档位', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      final pending = c.setGain(Gain.low);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent.single, [ProtocolStatus.outOfRange.code, 0x01]);
      await expectLater(
        pending,
        throwsA(isA<ProtocolStatusException>().having((e) => e.current, 'current', Gain.mid)),
      );
      await c.close();

      final d = SimulatedDsp();
      final reply = d.incoming.map(Frame.decode).first;
      await d.write(Frame(seq: 3, cmd: Cmd.setGain, payload: [0x03]).encode());
      expect((await reply).payload, [ProtocolStatus.outOfRange.code, 0x01]);
      d.dispose();
    });

    test('同时调用多条：排队一条一条发，各自拿到自己的应答', () async {
      final results = await Future.wait<Object>([
        client.setVolume(10),
        client.setLoMode(true),
        client.setMute(true),
        client.getState(),
      ]);
      expect(results[0], 10);
      expect(results[1], true);
      expect(results[2], true);
      expect((results[3] as DeviceStatus).isMuted, isTrue);
      expect(dsp.received.map((f) => f.seq), [1, 2, 3, 4]);
    });
  });

  group('第 7 节：状态码与重发', () {
    test('设备忙（04）：200ms 后用原序号重发一次，成功', () async {
      dsp.injectStatus(ProtocolStatus.busy);
      expect(await client.setVolume(14), 14);
      expect(dsp.received.map((f) => f.seq), [1, 1]);
    });

    test('连续两次设备忙：只重发一次，然后报错', () async {
      dsp.injectStatus(ProtocolStatus.busy, times: 2);
      await expectLater(
        client.setVolume(14),
        throwsA(isA<ProtocolStatusException>()
            .having((e) => e.status, 'status', ProtocolStatus.busy)
            .having((e) => e.current, 'current', 32)),
      );
      expect(dsp.received, hasLength(2));
    });

    test('请求在传输中损坏：设备回 ERROR(03)，App 用原序号重发一次', () async {
      dsp.corruptNextRequest();
      expect(await client.setGain(Gain.low), Gain.low);
      expect(dsp.corruptedCount, 1);
      expect(dsp.received.single.seq, 1);
    });

    test('参数超出范围（01）：异常里带设备当前值，供界面恢复', () async {
      dsp.injectStatus(ProtocolStatus.outOfRange);
      await expectLater(
        client.setGain(Gain.high),
        throwsA(isA<ProtocolStatusException>()
            .having((e) => e.current, 'current', Gain.mid)),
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
          client.setVolume(4), throwsA(isA<ProtocolTimeoutException>()));
    });

    test('应答丢了：超时；设备其实已执行，下一条照常', () async {
      dsp.dropReplies();
      await expectLater(
          client.setVolume(6), throwsA(isA<ProtocolTimeoutException>()));
      expect(dsp.status.volume, 6);
      expect(await client.getState(), const DeviceStatus(gain: Gain.mid, volume: 6, isMuted: false));
    });

    test('设备不认识的指令码：回“指令码 + 0x80”和状态码 02', () async {
      final d = SimulatedDsp();
      final reply = d.incoming.map(Frame.decode).first;
      await d.write(Frame(seq: 7, cmd: 0x20).encode());
      final r = await reply;
      expect(r.cmd, 0xA0);
      expect(r.seq, 0, reason: '现在的固件应答序号填 00');
      expect(r.payload, [ProtocolStatus.unsupportedCommand.code]);
      d.dispose();
    });

    test('超时后才到的应答被忽略，不会被错配给下一条请求', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      await expectLater(c.setVolume(10), throwsA(isA<ProtocolTimeoutException>()));
      final second = c.setVolume(12);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent[0], [0, 10]); // 第 1 条迟到的应答（序号 01）
      t.reply(t.sent[1], [0, 12]); // 第 2 条的应答（序号 02）
      expect(await second, 12);
      await c.close();
    });
  });

  group('拖音量：中途不等应答，只检验松手那条（硬件方 2026-12-13）', () {
    late _ManualTransport t;
    late ProtocolClient c;

    setUp(() {
      t = _ManualTransport();
      c = ProtocolClient(t, timeout: shortTimeout);
    });

    tearDown(() => c.close());

    test('中途的几条发出去就返回，不等应答；松手那条等它自己的应答，晚到的中途应答不算它的', () async {
      expect(await c.setVolume(10, waitForReply: false), 10);
      expect(await c.setVolume(20, waitForReply: false), 20);
      expect(t.sent.map((f) => f.payload), [
        [10],
        [20],
      ], reason: '没等应答，第二条接着就发了');

      var done = false;
      final last = c.setVolume(30)..whenComplete(() => done = true);
      await Future<void>.delayed(Duration.zero);
      expect(t.sent.length, 3);

      // 设备按顺序回，序号都填 00。前两条是中途那两条的应答。
      t.reply(t.sent[0], [0, 10], seq: 0);
      t.reply(t.sent[1], [0, 20], seq: 0);
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse, reason: '中途的应答不能当成松手那条的');

      t.reply(t.sent[2], [0, 30], seq: 0);
      expect(await last, 30);
    });

    test('中途那条被拒绝（状态码不是 00）：不检验，不影响松手那条', () async {
      await c.setVolume(64, waitForReply: false);
      final last = c.setVolume(40);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent[0], [ProtocolStatus.outOfRange.code, 32], seq: 0);
      t.reply(t.sent[1], [0, 40], seq: 0);
      expect(await last, 40);
    });

    test('中途有应答丢了：松手那条的应答（成功、音量对得上）照样认', () async {
      await c.setVolume(10, waitForReply: false);
      await c.setVolume(20, waitForReply: false);
      final last = c.setVolume(30);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent[2], [0, 30], seq: 0); // 中途两条的应答都没来
      expect(await last, 30);

      // 之后的指令不受影响。
      final next = c.setVolume(31);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent[3], [0, 31], seq: 0);
      expect(await next, 31);
    });

    test('中途的应答都到了以后，松手那条被拒绝：照常报错，带回设备当前音量', () async {
      await c.setVolume(10, waitForReply: false);
      t.reply(t.sent[0], [0, 10], seq: 0); // 中途那条的应答先到了
      final last = c.setVolume(64);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent[1], [ProtocolStatus.outOfRange.code, 10], seq: 0);
      await expectLater(
        last,
        throwsA(isA<ProtocolStatusException>().having((e) => e.current, 'current', 10)),
      );
    });

    test('有请求在等应答时，中途那条排在它后面发（一次只等一条的约定不变）', () async {
      final state = c.getState();
      await Future<void>.delayed(Duration.zero);
      final volume = c.setVolume(10, waitForReply: false);
      await Future<void>.delayed(Duration.zero);
      expect(t.sent.map((f) => f.cmd), [Cmd.getState]);

      t.reply(t.sent[0], [0, 1, 32, 0, 0, 0, 0, 0, 0, 0], seq: 0);
      await state;
      expect(await volume, 10);
      expect(t.sent.map((f) => f.cmd), [Cmd.getState, Cmd.setVolume]);
    });
  });

  group('第 6 节：主动上报', () {
    test('设备按键 → NOTIFY_STATE，带完整的状态', () async {
      final next = client.notifications.first;
      dsp.pressButtons(lineOut: true, volume: 10);
      final n = await next as StateChanged;
      expect(n.status,
          const DeviceStatus(gain: Gain.mid, volume: 10, isMuted: false, isLineOut: true));
    });

    test('按键切换增益：上报里的音量不变（Q2）', () async {
      await client.setVolume(13);
      final next = client.notifications.first;
      dsp.pressButtons(gain: Gain.high);
      expect((await next as StateChanged).status.volume, 13);
    });

    test('设备上的增益键 L → M → H → L、LO 键：各改各的字段', () async {
      await client.setGain(Gain.low);
      final got = <DeviceStatus>[];
      final sub = client.notifications.listen((n) => got.add((n as StateChanged).status));
      dsp.pressGainKey();
      dsp.pressGainKey();
      dsp.pressLoKey();
      dsp.pressGainKey();
      dsp.pressLoKey();
      await Future<void>.delayed(Duration.zero);
      expect(got.map((s) => (s.gain, s.isLineOut)), [
        (Gain.mid, false),
        (Gain.high, false),
        (Gain.high, true),
        (Gain.low, true),
        (Gain.low, false),
      ]);
      await sub.cancel();
    });

    test('设备上切换工作模式 → NOTIFY_STATE，其他字段不变', () async {
      await client.setVolume(13);
      final next = client.notifications.first;
      dsp.switchWorkMode(WorkMode.bluetooth);
      expect((await next as StateChanged).status,
          const DeviceStatus(
              gain: Gain.mid, volume: 13, isMuted: false, workMode: WorkMode.bluetooth));
    });

    test('低电量状态变化时上报；同一状态不重复上报', () async {
      final got = <DeviceStatus>[];
      final sub = client.notifications.listen((n) => got.add((n as StateChanged).status));
      dsp.setLowBattery(true);
      dsp.setLowBattery(true);
      dsp.setLowBattery(false);
      dsp.setLowBattery(false);
      await Future<void>.delayed(Duration.zero);
      expect(got.map((s) => s.isLowBattery), [true, false]);
      await sub.cancel();
    });

    test('NOTIFY_STATE 不是 9 字节或取值不对时丢弃', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      final got = <DeviceNotification>[];
      c.notifications.listen(got.add);
      t.push(Frame(seq: 0, cmd: Cmd.notifyState, payload: [0x01, 0x20, 0x00])); // v0.3 的 3 字节
      t.push(Frame(seq: 0, cmd: Cmd.notifyState, payload: [0x01, 0x20, 0x00, 0x01])); // 草拟的 4 字节
      // 带 EQ 的 8 字节草案
      t.push(Frame(
          seq: 0, cmd: Cmd.notifyState, payload: [0x01, 0x20, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x00]));
      void push(List<int> payload) =>
          t.push(Frame(seq: 0, cmd: Cmd.notifyState, payload: payload));
      push([0x01, 0x20, 0x00, 0x00, 0x00, 0x00]); // 2026-12-10 版的 6 字节
      push([0x03, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
      push([0x01, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x06, 0x00]);
      push([0x01, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x07]);
      push([0x01, 0x20, 0x00, 0x01, 0x01, 0x00, 0x00, 0x03, 0x01]);
      await Future<void>.delayed(Duration.zero);
      expect(got.map((n) => (n as StateChanged).status), [
        const DeviceStatus(
          gain: Gain.mid,
          volume: 0x20,
          isMuted: false,
          workMode: WorkMode.bluetooth,
          isLineOut: true,
          filter: DigitalFilter.shortDelaySlowRollOff,
          isLowBattery: true,
        ),
      ]);
      await c.close();
    });

    test('v0.1 的电量上报（41）被忽略，不会报错', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      final got = <DeviceNotification>[];
      c.notifications.listen(got.add);
      t.push(Frame(seq: 0, cmd: 0x41, payload: [30, 1]));
      t.push(Frame(seq: 0, cmd: Cmd.notifyState, payload: [0, 2, 0, 0, 0, 0, 0, 0, 0]));
      await Future<void>.delayed(Duration.zero);
      expect(got, hasLength(1));
      expect((got.single as StateChanged).status.volume, 2);
      await c.close();
    });

    test('上报不会被当成应答', () async {
      final pending = client.setVolume(16);
      dsp.pressButtons(volume: 1);
      expect(await pending, 16);
    });
  });

  group('App 端收包：拆包和粘包（第 2 节，串口可能拆分或合并数据）', () {
    test('一条应答被拆成两次通知：拼起来再解', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      final pending = c.setVolume(20);
      await Future<void>.delayed(Duration.zero);
      final bytes = t.replyBytes(t.sent.single, [0, 20]);
      t.pushBytes(bytes.sublist(0, 3));
      t.pushBytes(bytes.sublist(3));
      expect(await pending, 20);
      await c.close();
    });

    test('一条应答和一条上报粘在一次通知里：各自分发', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      final notified = c.notifications.first;
      final volume = c.setVolume(20);
      final mute = c.setMute(true);
      await Future<void>.delayed(Duration.zero);
      t.pushBytes([
        ...Frame(
                seq: Protocol.notifySeq,
                cmd: Cmd.notifyState,
                payload: [0x02, 0x0A, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02, 0x00])
            .encode(),
        ...t.replyBytes(t.sent[0], [0, 20], seq: 0),
      ]);
      expect(await volume, 20);
      await Future<void>.delayed(Duration.zero);
      t.reply(t.sent[1], [0, 1], seq: 0);
      expect(await mute, isTrue);
      expect(
          ((await notified) as StateChanged).status,
          const DeviceStatus(gain: Gain.high, volume: 10, isMuted: false, isLineOut: true));
      await c.close();
    });

    test('应答前面有垃圾字节：跳过后照常解出', () async {
      final t = _ManualTransport();
      final c = ProtocolClient(t, timeout: shortTimeout);
      final pending = c.setMute(true);
      await Future<void>.delayed(Duration.zero);
      t.pushBytes([0x00, 0xA5, 0x13, ...t.replyBytes(t.sent.single, [0, 1])]);
      expect(await pending, isTrue);
      await c.close();
    });
  });

  test('默认超时是 2 秒（第 7.2 节、PRD C-06）', () {
    expect(Protocol.responseTimeout, const Duration(seconds: 2));
    final t = _ManualTransport();
    final c = ProtocolClient(t);
    expect(c.timeout, const Duration(seconds: 2));
    c.close();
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

    test('断开后重连：新建客户端重新握手，读到断开前的设置（断电保存）', () async {
      await client.setLoMode(true);
      await client.setVolume(15);
      // 切换工作模式设备会重启：蓝牙断开。
      await client.setWorkMode(WorkMode.bluetooth);
      await until(() => client.isClosed);
      await expectLater(dsp.write(Frame(seq: 1, cmd: Cmd.getState).encode()),
          throwsStateError);

      dsp.reconnect();
      final again = connect(dsp);
      final r = await again.handshake() as HandshakeOk;
      expect(
          r.status,
          const DeviceStatus(
              gain: Gain.mid,
              volume: 15,
              isMuted: false,
              isLineOut: true,
              workMode: WorkMode.bluetooth));
      await again.close();
    });
  });

  group('应答序号填 00（2026-12-10：芯片带不回序号），App 一次只等一条', () {
    late _ManualTransport t;
    late ProtocolClient c;

    setUp(() {
      t = _ManualTransport();
      c = ProtocolClient(t, timeout: shortTimeout);
    });

    tearDown(() => c.close());

    test('模拟设备默认和现在的固件一样：应答序号 00；握手、设置、查询都正常', () async {
      final zero = SimulatedDsp();
      final replies = <Frame>[];
      zero.incoming.map(Frame.decode).listen(replies.add);
      final c2 = connect(zero);
      expect(await c2.handshake(), isA<HandshakeOk>());
      expect(await c2.setVolume(20), 20);
      expect(await c2.setLoMode(true), isTrue);
      expect(replies.map((f) => f.seq).toSet(), {0});
      expect(zero.received.map((f) => f.seq), [1, 2, 3, 4], reason: 'App 发的序号照常递增');
      await c2.close();
      zero.dispose();
    });

    test('以后固件能带回序号（echoSeq）也照常工作', () async {
      final echo = SimulatedDsp(echoSeq: true);
      final c2 = connect(echo);
      expect(await c2.handshake(), isA<HandshakeOk>());
      expect(await c2.setMute(true), isTrue);
      await c2.close();
      echo.dispose();
    });

    test('上一条收到应答之前，下一条不发', () async {
      final volume = c.setVolume(20);
      final mute = c.setMute(true);
      final state = c.getState();
      await pumpEventQueue();
      expect(t.sent.map((f) => f.cmd), [Cmd.setVolume]);

      t.reply(t.sent[0], [0, 20], seq: 0);
      expect(await volume, 20);
      await pumpEventQueue();
      expect(t.sent.map((f) => f.cmd), [Cmd.setVolume, Cmd.setMute]);

      t.reply(t.sent[1], [0, 1], seq: 0);
      expect(await mute, isTrue);
      await pumpEventQueue();
      t.reply(t.sent[2], [0, 1, 20, 1, 0, 0, 0, 0, 0, 0], seq: 0);
      expect((await state).volume, 20);
    });

    test('上一条超时后才发下一条', () async {
      final first = c.setVolume(20);
      final second = c.setMute(true);
      await expectLater(first, throwsA(isA<ProtocolTimeoutException>()));
      await pumpEventQueue();
      expect(t.sent.map((f) => f.cmd), [Cmd.setVolume, Cmd.setMute]);
      t.reply(t.sent[1], [0, 1], seq: 0);
      expect(await second, isTrue);
    });

    test('拖音量：排队的同类请求只发最新的，被替换的调用拿到最新的结果', () async {
      final v10 = c.setVolume(10);
      final v11 = c.setVolume(11);
      final v12 = c.setVolume(12);
      await pumpEventQueue();
      t.reply(t.sent[0], [0, 10], seq: 0);
      expect(await v10, 10);
      await pumpEventQueue();
      expect(t.sent.map((f) => f.payload.single), [10, 12], reason: '11 没发');
      t.reply(t.sent[1], [0, 12], seq: 0);
      expect(await v11, 12);
      expect(await v12, 12);
    });

    test('替换时新的排到队尾，不会跑到中间那条前面', () async {
      final lo = c.setLoMode(true); // 发出去，在等应答
      final gain = c.setGain(Gain.high); // 排队
      final loOn = c.setLoMode(true); // 排队
      final loOff = c.setLoMode(false); // 替换 loOn，排在 SET_GAIN 后面
      await pumpEventQueue();
      t.reply(t.sent[0], [0, 1], seq: 0);
      await lo;
      await pumpEventQueue();
      t.reply(t.sent[1], [0, 2], seq: 0);
      await gain;
      await pumpEventQueue();
      t.reply(t.sent[2], [0, 0], seq: 0);
      expect(await loOn, isFalse);
      expect(await loOff, isFalse);
      expect(t.sent.map((f) => (f.cmd, f.payload.single)), [
        (Cmd.setLoMode, 1),
        (Cmd.setGain, 2),
        (Cmd.setLoMode, 0),
      ]);
    });

    test('SET_EQ 不同频点不合并，同一频点合并', () async {
      final first = c.setEq(const EqPoint(0, 1));
      final band1 = c.setEq(const EqPoint(1, 2));
      final band2a = c.setEq(const EqPoint(2, 3));
      final band2b = c.setEq(const EqPoint(2, 4));
      final replies = [
        [0, 0, 0x0D],
        [0, 1, 0x0E],
        [0, 2, 0x10],
      ];
      for (var i = 0; i < replies.length; i++) {
        await pumpEventQueue();
        t.reply(t.sent[i], replies[i], seq: 0);
      }
      expect(await first, const EqPoint(0, 1));
      expect(await band1, const EqPoint(1, 2));
      expect(await band2a, const EqPoint(2, 4));
      expect(await band2b, const EqPoint(2, 4));
      expect(t.sent.map((f) => f.payload.first), [0, 1, 2]);
    });

    test('ERROR 帧序号 00：配给正在等的那条，立即按 03 重发一次', () async {
      final pending = c.setVolume(30);
      await pumpEventQueue();
      t.reply(t.sent[0], [ProtocolStatus.checksumError.code], seq: 0, cmd: Cmd.error);
      await pumpEventQueue();
      expect(t.sent, hasLength(2));
      t.reply(t.sent[1], [0, 30], seq: 0);
      expect(await pending, 30);
    });

    test('应答码对不上（别的指令迟到的应答）：丢掉，继续等', () async {
      final state = c.getState();
      await pumpEventQueue();
      t.reply(t.sent[0], [0, 9], seq: 0, cmd: Cmd.responseOf(Cmd.setVolume));
      t.reply(t.sent[0], [0, 1, 20, 1, 0, 0, 0, 0, 0, 0], seq: 0);
      expect((await state).volume, 20);
    });

    test('带回的序号和请求不一样：丢掉', () async {
      final first = c.setVolume(10);
      await pumpEventQueue();
      t.reply(t.sent[0], [0, 10], seq: 0x42);
      await expectLater(first, throwsA(isA<ProtocolTimeoutException>()));
    });

    test('关闭时：正在等的和排队的请求都以 ProtocolClosedException 结束', () async {
      final a = c.setVolume(1);
      final b = c.setMute(true);
      await pumpEventQueue();
      final both = Future.wait([
        expectLater(a, throwsA(isA<ProtocolClosedException>())),
        expectLater(b, throwsA(isA<ProtocolClosedException>())),
      ]);
      await c.close();
      await both;
    });
  });

  group('免应答模式（NO_ACK，临时）', () {
    late SimulatedDsp silent;
    late ProtocolClient c;

    setUp(() {
      silent = SimulatedDsp(legacyFirmware: true); // 收到指令不回应答，和现在的样机一样
      c = ProtocolClient(silent, timeout: shortTimeout, noAck: true);
    });

    tearDown(() async {
      await c.close();
      silent.dispose();
    });

    test('设置指令照常发出，不等应答，直接返回请求的值', () async {
      final watch = Stopwatch()..start();
      expect(await c.setGain(Gain.high), Gain.high);
      expect(await c.setVolume(40), 40);
      expect(await c.setMute(true), isTrue);
      expect(await c.setWorkMode(WorkMode.bluetooth), WorkMode.bluetooth);
      expect(await c.setLoMode(true), isTrue);
      expect(watch.elapsed, lessThan(shortTimeout));

      await pumpEventQueue();
      expect(silent.received.map((f) => f.cmd),
          [Cmd.setGain, Cmd.setVolume, Cmd.setMute, Cmd.setWorkMode, Cmd.setLoMode]);
      expect(silent.received.map((f) => f.payload), [
        [GainCodec.encode(Gain.high)],
        [40],
        [1],
        [WorkModeCodec.encode(WorkMode.bluetooth)],
        [LoModeCodec.encode(true)],
      ]);
      expect(silent.received.map((f) => f.seq).toSet(), hasLength(5), reason: '序号照常递增');
    });

    test('查询指令照常等应答：设备不回就超时', () async {
      await expectLater(c.getState(), throwsA(isA<ProtocolTimeoutException>()));
    });

    test('设备其实回了应答也没关系：当作过期应答丢掉', () async {
      final replying = SimulatedDsp();
      final c2 = ProtocolClient(replying, timeout: shortTimeout, noAck: true);
      expect(await c2.setVolume(10), 10);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(replying.status.volume, 10);
      expect(await c2.getState(), isA<DeviceStatus>());
      await c2.close();
      replying.dispose();
    });

    test('关闭后再发：ProtocolClosedException', () async {
      await c.close();
      await expectLater(c.setVolume(1), throwsA(isA<ProtocolClosedException>()));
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

  /// 回 [request] 的应答。[seq] 不传时带回请求的序号；传 0 模拟现在的固件。
  void reply(Frame request, List<int> payload, {int? seq, int? cmd}) =>
      _controller.add(replyBytes(request, payload, seq: seq, cmd: cmd));

  /// [request] 的应答帧的字节，不发出去（给拆包、粘包用例自己切）。
  Uint8List replyBytes(Frame request, List<int> payload, {int? seq, int? cmd}) => Frame(
        seq: seq ?? request.seq,
        cmd: cmd ?? Cmd.responseOf(request.cmd),
        payload: payload,
      ).encode();

  /// 按原样发一段字节，不保证是完整的一帧。
  void pushBytes(List<int> bytes) => _controller.add(Uint8List.fromList(bytes));

  /// 设备主动发一帧（上报）。
  void push(Frame frame) => _controller.add(frame.encode());
}
