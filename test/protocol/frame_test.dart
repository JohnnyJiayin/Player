import 'package:bt_remote/models/digital_filter.dart';
import 'package:bt_remote/models/eq_settings.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/models/work_mode.dart';
import 'package:bt_remote/protocol/crc8.dart';
import 'package:bt_remote/protocol/frame.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> bytes(String hexString) => [
      for (final s in hexString.split(' ')) int.parse(s, radix: 16),
    ];

/// 协议文档（硬件方 2026-12-17 版）里的示例帧，按第 3 节重新算过 CRC。
///
/// 文档里有几帧还没跟着这一版更新（5.1 应答的 CRC、5.2 的 CRC、6.1 的长度和多出来的状态码、5.4 应答的序号和长度），
/// 这里用的是按协议算出来的正确字节，差异见 `docs/protocol-eq.md`。5.9 SET_EQ、5.10 SET_FILTER 文档里没有示例，是自己算的。
const docVectors = <String, String>{
  '3.2 SET_VOLUME 60 请求': 'A5 5A 01 05 11 01 3C 44 AA 55',
  '3.2 SET_VOLUME 应答': 'A5 5A 01 05 91 02 00 3C E6 AA 55',
  '5.1 GET_DEVICE_INFO 请求': 'A5 5A 01 01 01 00 68 AA 55',
  '5.1 GET_DEVICE_INFO 应答': 'A5 5A 01 01 81 04 00 01 01 00 F8 AA 55',
  '5.2 GET_STATE 请求': 'A5 5A 01 02 03 00 FF AA 55',
  '5.2 GET_STATE 应答': 'A5 5A 01 02 83 0A 00 01 32 00 00 00 01 0B 00 00 5D AA 55',
  '5.4 SET_GAIN H 请求': 'A5 5A 01 06 10 01 02 AF AA 55',
  '5.4 SET_GAIN 应答': 'A5 5A 01 06 90 02 00 02 EC AA 55',
  '5.7 SET_WORK_MODE 蓝牙 请求': 'A5 5A 01 07 13 01 01 0D AA 55',
  '5.7 SET_WORK_MODE 应答': 'A5 5A 01 07 93 02 00 01 BD AA 55',
  '5.8 SET_LO_MODE LO 请求': 'A5 5A 01 08 14 01 01 C9 AA 55',
  '5.8 SET_LO_MODE 应答': 'A5 5A 01 08 94 02 00 01 EF AA 55',
  '5.9 SET_EQ 31Hz +6dB 请求': 'A5 5A 01 09 15 02 00 12 D3 AA 55',
  '5.9 SET_EQ 应答': 'A5 5A 01 09 95 03 00 00 12 B5 AA 55',
  '5.10 SET_FILTER 02 请求': 'A5 5A 01 0A 16 01 02 3A AA 55',
  '5.10 SET_FILTER 应答': 'A5 5A 01 0A 96 02 00 02 0E AA 55',
  '6.1 NOTIFY_STATE': 'A5 5A 01 00 40 09 01 32 00 00 00 01 0B 00 00 9C AA 55',
  '6.1 NOTIFY_STATE EQ 占位、滤波器 05、低电量': 'A5 5A 01 00 40 09 01 32 00 00 00 00 00 05 01 20 AA 55',
  // 现在的固件应答序号填 00（2026-12-10，芯片带不回序号）。
  '序号 00 GET_DEVICE_INFO 应答': 'A5 5A 01 00 81 04 00 01 01 00 27 AA 55',
  '序号 00 GET_STATE 应答': 'A5 5A 01 00 83 0A 00 01 32 00 00 00 00 00 00 00 88 AA 55',
  '序号 00 SET_VOLUME 60 应答': 'A5 5A 01 00 91 02 00 3C 0B AA 55',
  '序号 00 SET_LO_MODE 应答': 'A5 5A 01 00 94 02 00 01 F6 AA 55',
  '序号 00 SET_EQ 应答': 'A5 5A 01 00 95 03 00 00 12 D3 AA 55',
  '序号 00 SET_FILTER 应答': 'A5 5A 01 00 96 02 00 02 D3 AA 55',
};

void main() {
  group('CRC-8', () {
    test('标准校验值 123456789 → F4（第 3.1 节）', () {
      expect(crc8('123456789'.codeUnits), 0xF4);
    });

    test('空数据为 00', () => expect(crc8(const []), 0x00));
  });

  group('文档示例帧', () {
    for (final MapEntry(key: name, value: hexString) in docVectors.entries) {
      test('$name 能解码，重新编码后字节完全一致', () {
        final raw = bytes(hexString);
        final frame = Frame.decode(raw);
        expect(hex(frame.encode()), hexString);
      });
    }

    test('3.2：音量 60，序号 05 编出来就是文档里的字节（带帧尾 AA 55）；应答解出音量 60', () {
      final f = Frame(seq: 0x05, cmd: Cmd.setVolume, payload: [0x3C]);
      expect(hex(f.encode()), docVectors['3.2 SET_VOLUME 60 请求']);
      final ack = Frame.decode(bytes(docVectors['3.2 SET_VOLUME 应答']!));
      expect(ack.cmd, Cmd.responseOf(Cmd.setVolume));
      expect(ack.payload.first, 0x00);
      expect(VolumeCodec.decode(ack.payload.sublist(1)), 60);
    });

    test('5.1 应答 4 字节：协议 1，Forms，USB 模式；没有固件版本号', () {
      final f = Frame.decode(bytes(docVectors['5.1 GET_DEVICE_INFO 应答']!));
      expect(f.cmd, Cmd.responseOf(Cmd.getDeviceInfo));
      expect(f.payload, hasLength(4));
      expect(f.payload.first, 0x00);
      final info = DeviceInfo.decode(f.payload.sublist(1));
      expect(
        info,
        const DeviceInfo(protocolVersion: 1, modelCode: 0x01, workMode: WorkMode.usb),
      );
      expect(info.model, DeviceModel.forms);
    });

    test('5.1：编出来就是文档里的应答字节', () {
      const info = DeviceInfo(protocolVersion: 1, modelCode: 0x01, workMode: WorkMode.usb);
      final f = Frame(
        seq: 0x01,
        cmd: Cmd.responseOf(Cmd.getDeviceInfo),
        payload: [0x00, ...info.encode()],
      );
      expect(hex(f.encode()), docVectors['5.1 GET_DEVICE_INFO 应答']);
    });

    test('5.1：work_mode 01 = 蓝牙', () {
      expect(DeviceInfo.decode([0x01, 0x01, 0x01]).workMode, WorkMode.bluetooth);
    });

    test('5.1：旧的 3 字节格式（不带 work_mode）、带固件版本的旧格式都不接受', () {
      expect(() => DeviceInfo.decode([0x01, 0x01]), throwsFormatException);
      expect(() => DeviceInfo.decode([0x01, 0x01, 0x01, 0x00, 0x00]), throwsFormatException);
    });

    test('5.1：work_mode 不在定义里（02）→ FormatException', () {
      expect(() => DeviceInfo.decode([0x01, 0x01, 0x02]), throwsFormatException);
    });

    test('5.2 应答 10 字节（状态码 + 9）：M 档、音量 50、未静音、USB、增益模式、滤波器 00、电量正常', () {
      final f = Frame.decode(bytes(docVectors['5.2 GET_STATE 应答']!));
      expect(f.cmd, Cmd.responseOf(Cmd.getState));
      expect(f.payload, hasLength(10));
      expect(f.payload.first, 0x00);
      expect(
        DeviceStatus.decode(f.payload.sublist(1)),
        const DeviceStatus(
          gain: Gain.mid,
          volume: 50,
          isMuted: false,
          workMode: WorkMode.usb,
          isLineOut: false,
          filter: DigitalFilter.sharpRollOff,
          isLowBattery: false,
        ),
      );
    });

    test('5.4 SET_GAIN：请求 H 编出来就是文档里的字节；应答切到 H，没有音量', () {
      final req = Frame(seq: 0x06, cmd: Cmd.setGain, payload: [GainCodec.encode(Gain.high)]);
      expect(hex(req.encode()), docVectors['5.4 SET_GAIN H 请求']);
      final f = Frame.decode(bytes(docVectors['5.4 SET_GAIN 应答']!));
      expect(f.payload, [0x00, 0x02]);
      expect(GainCodec.decodeData(f.payload.sublist(1)), Gain.high);
    });

    test('5.7 SET_WORK_MODE：切到蓝牙的请求和应答', () {
      expect(Cmd.setWorkMode, 0x13);
      final req = Frame(
          seq: 0x07, cmd: Cmd.setWorkMode, payload: [WorkModeCodec.encode(WorkMode.bluetooth)]);
      expect(hex(req.encode()), docVectors['5.7 SET_WORK_MODE 蓝牙 请求']);
      final f = Frame.decode(bytes(docVectors['5.7 SET_WORK_MODE 应答']!));
      expect(f.cmd, 0x93);
      expect(f.payload.first, 0x00);
      expect(WorkModeCodec.decodeData(f.payload.sublist(1)), WorkMode.bluetooth);
    });

    test('5.8 SET_LO_MODE：切到 LO 的请求和应答', () {
      expect(Cmd.setLoMode, 0x14);
      final req = Frame(seq: 0x08, cmd: Cmd.setLoMode, payload: [LoModeCodec.encode(true)]);
      expect(hex(req.encode()), docVectors['5.8 SET_LO_MODE LO 请求']);
      final f = Frame.decode(bytes(docVectors['5.8 SET_LO_MODE 应答']!));
      expect(f.cmd, 0x94);
      expect(f.payload.first, 0x00);
      expect(LoModeCodec.decodeData(f.payload.sublist(1)), isTrue);
    });

    test('5.9 SET_EQ：31Hz +6dB 的请求和应答', () {
      expect(Cmd.setEq, 0x15);
      final req = Frame(seq: 0x09, cmd: Cmd.setEq, payload: EqCodec.encodePoint(const EqPoint(0, 6)));
      expect(hex(req.encode()), docVectors['5.9 SET_EQ 31Hz +6dB 请求']);
      final f = Frame.decode(bytes(docVectors['5.9 SET_EQ 应答']!));
      expect(f.cmd, 0x95);
      expect(f.payload.first, 0x00);
      expect(EqCodec.decodePoint(f.payload.sublist(1)), const EqPoint(0, 6));
    });

    test('5.10 SET_FILTER：切到 02 的请求和应答', () {
      expect(Cmd.setFilter, 0x16);
      final req = Frame(
          seq: 0x0A,
          cmd: Cmd.setFilter,
          payload: [FilterCodec.encode(DigitalFilter.shortDelaySharpRollOff)]);
      expect(hex(req.encode()), docVectors['5.10 SET_FILTER 02 请求']);
      final f = Frame.decode(bytes(docVectors['5.10 SET_FILTER 应答']!));
      expect(f.cmd, 0x96);
      expect(f.payload.first, 0x00);
      expect(FilterCodec.decodeData(f.payload.sublist(1)), DigitalFilter.shortDelaySharpRollOff);
    });

    test('6.1 上报 9 字节：M 档、音量 50、未静音、USB、增益模式、滤波器 00、电量正常', () {
      final f = Frame.decode(bytes(docVectors['6.1 NOTIFY_STATE']!));
      expect(f.isNotify, isTrue);
      expect(f.payload, hasLength(9));
      final n = DeviceNotification.decode(f.cmd, f.payload) as StateChanged;
      expect(
          n.status,
          const DeviceStatus(
              gain: Gain.mid, volume: 50, isMuted: false, filter: DigitalFilter.sharpRollOff));
    });

    test('6.1 上报：EQ 占位 00 00，倒数第二个字节是滤波器，低电量时最后一个字节是 01', () {
      final f = Frame.decode(bytes(docVectors['6.1 NOTIFY_STATE EQ 占位、滤波器 05、低电量']!));
      final n = DeviceNotification.decode(f.cmd, f.payload) as StateChanged;
      expect(n.status,
          const DeviceStatus(
              gain: Gain.mid,
              volume: 50,
              isMuted: false,
              filter: DigitalFilter.lowDispersionShortDelay,
              isLowBattery: true));
      // 编码回去和文档字节一致
      final again = Frame(seq: 0, cmd: Cmd.notifyState, payload: n.status.encode());
      expect(hex(again.encode()), docVectors['6.1 NOTIFY_STATE EQ 占位、滤波器 05、低电量']);
    });
  });

  group('Frame', () {
    test('最长 20 字节：固定 9 字节（含帧尾）+ 数据最多 11 字节', () {
      expect(Protocol.maxPayloadLength, 11);
      final f = Frame(seq: 1, cmd: 0x02, payload: List.filled(11, 0x41));
      expect(f.encode().length, Protocol.maxFrameLength);
      expect(() => Frame(seq: 1, cmd: 0x02, payload: List.filled(12, 0)),
          throwsArgumentError);
    });

    test('最长的应答 SET_EQ / GET_STATE 放得进一帧', () {
      expect(1 + EqCodec.length, lessThanOrEqualTo(Protocol.maxPayloadLength));
      expect(1 + DeviceStatus.length, lessThanOrEqualTo(Protocol.maxPayloadLength));
    });

    test('帧尾固定是 AA 55，不参与 CRC', () {
      final f = Frame(seq: 1, cmd: Cmd.getState).encode();
      expect(f.sublist(f.length - 2), [0xAA, 0x55]);
      expect(f[f.length - 3], crc8(f.sublist(2, f.length - 3)));
    });

    test('帧尾不对（或者没有帧尾的旧格式）不接受', () {
      final good = bytes(docVectors['5.1 GET_DEVICE_INFO 请求']!);
      expect(() => Frame.decode([...good.take(good.length - 1), 0x00]), throwsFormatException);
      expect(() => Frame.decode(good.take(good.length - 2).toList()), throwsFormatException,
          reason: '没有帧尾的旧格式');
      final events = FrameDecoder().add([...good.take(good.length - 2), 0x55, 0xAA]);
      expect(events.single, isA<CorruptedFrame>());
    });

    test('字节越界报错', () {
      expect(() => Frame(seq: 256, cmd: 1), throwsRangeError);
      expect(() => Frame(seq: 1, cmd: 1, payload: [300]), throwsRangeError);
    });

    test('decode 拒绝 CRC 错误、多余字节和不完整的帧', () {
      final good = bytes(docVectors['5.1 GET_DEVICE_INFO 请求']!);
      final crcAt = good.length - 3;
      expect(() => Frame.decode([...good]..[crcAt] ^= 0xFF), throwsFormatException);
      expect(() => Frame.decode([...good, 0x00]), throwsFormatException);
      expect(() => Frame.decode([0x00, ...good]), throwsFormatException);
      expect(() => Frame.decode(good.take(5).toList()), throwsFormatException);
    });
  });

  group('FrameDecoder（DSP 端字节流切帧）', () {
    final a = bytes(docVectors['3.2 SET_VOLUME 60 请求']!);
    final b = bytes(docVectors['5.4 SET_GAIN H 请求']!);

    List<Frame> frames(List<DecodeEvent> events) =>
        [for (final e in events) if (e is DecodedFrame) e.frame];

    test('一帧被拆成单字节逐个到达', () {
      final d = FrameDecoder();
      final out = <DecodeEvent>[];
      for (final byte in a) {
        out.addAll(d.add([byte]));
      }
      expect(frames(out), [Frame.decode(a)]);
      expect(d.pendingBytes, 0);
    });

    test('两帧粘在一起到达', () {
      expect(frames(FrameDecoder().add([...a, ...b])),
          [Frame.decode(a), Frame.decode(b)]);
    });

    test('帧前面的垃圾字节被跳过（包括单独的 A5）', () {
      expect(frames(FrameDecoder().add([0x00, 0xA5, 0x13, 0xA5, ...a])),
          [Frame.decode(a)]);
    });

    test('帧头被拆在两次之间', () {
      final d = FrameDecoder();
      expect(d.add([0x77, 0xA5]), isEmpty);
      expect(frames(d.add(a.sublist(1))), [Frame.decode(a)]);
    });

    test('CRC 错：报告坏帧（带原序号），然后继续解出后面的好帧', () {
      final bad = [...a]..[a.length - 3] ^= 0xFF;
      final events = FrameDecoder().add([...bad, ...b]);
      expect(events.first, isA<CorruptedFrame>());
      expect((events.first as CorruptedFrame).seq, 0x05);
      expect(frames(events), [Frame.decode(b)]);
    });

    test('长度字段超过 11：当作噪声丢掉，重新找帧头', () {
      final events = FrameDecoder().add([0xA5, 0x5A, 0x01, 0x01, 0x01, 0x20, ...b]);
      expect(frames(events), [Frame.decode(b)]);
      expect(events.whereType<CorruptedFrame>(), isEmpty);
    });
  });

  group('数据解码', () {
    test('增益编码和文档一致：L=00 M=01 H=02，没有 03', () {
      expect(Gain.values.map(GainCodec.encode), [0, 1, 2]);
      for (final g in Gain.values) {
        expect(GainCodec.decode(GainCodec.encode(g)), g);
      }
      expect(() => GainCodec.decode(3), throwsFormatException);
    });

    test('工作模式 USB=00 蓝牙=01；LO 模式 增益模式=00 LO=01', () {
      expect(WorkModeCodec.encode(WorkMode.usb), 0x00);
      expect(WorkModeCodec.encode(WorkMode.bluetooth), 0x01);
      expect(() => WorkModeCodec.decode(2), throwsFormatException);
      expect(LoModeCodec.encode(false), 0x00);
      expect(LoModeCodec.encode(true), 0x01);
      expect(() => LoModeCodec.decode(2), throwsFormatException);
    });

    test('滤波器编码 00–05 按芯片手册 Table 25 的顺序，没有 06', () {
      const table = [
        DigitalFilter.sharpRollOff,
        DigitalFilter.slowRollOff,
        DigitalFilter.shortDelaySharpRollOff,
        DigitalFilter.shortDelaySlowRollOff,
        DigitalFilter.superSlowRollOff,
        DigitalFilter.lowDispersionShortDelay,
      ];
      expect(table.toSet(), DigitalFilter.values.toSet());
      for (var code = 0; code < table.length; code++) {
        expect(FilterCodec.decode(code), table[code]);
        expect(FilterCodec.encode(table[code]), code);
      }
      expect(() => FilterCodec.decode(6), throwsFormatException);
      expect(() => FilterCodec.decodeData([]), throwsFormatException);
      expect(() => FilterCodec.decodeData([0, 0]), throwsFormatException);
    });

    test('音量 0–64：00 和 40（64）都合法，41（65）报错', () {
      expect(DeviceStatus.decode([0, 0x00, 0, 0, 0, 0, 0, 0, 0]).volume, 0);
      expect(DeviceStatus.decode([0, 0x40, 0, 0, 0, 0, 0, 0, 0]).volume, 64);
      expect(() => DeviceStatus.decode([0, 0x41, 0, 0, 0, 0, 0, 0, 0]), throwsFormatException);
      expect(VolumeCodec.decode([0x40]), 64);
      expect(() => VolumeCodec.decode([0x41]), throwsFormatException);
    });

    test('DeviceStatus 按 gain、volume、mute、work_mode、lo_mode、EQ 占位、filter、low_battery 编码，再解码不变', () {
      const s = DeviceStatus(
        gain: Gain.high,
        volume: 16,
        isMuted: true,
        workMode: WorkMode.bluetooth,
        isLineOut: true,
        filter: DigitalFilter.superSlowRollOff,
        isLowBattery: true,
      );
      expect(s.encode(), [0x02, 0x10, 0x01, 0x01, 0x01, 0x00, 0x00, 0x04, 0x01]);
      expect(DeviceStatus.decode(s.encode()), s);
    });

    test('状态里的 EQ 字节是占位：填什么都不影响解码结果（2026-12-17 硬件方）', () {
      final zero = DeviceStatus.decode([1, 8, 0, 0, 0, 0x00, 0x00, 3, 0]);
      expect(DeviceStatus.decode([1, 8, 0, 0, 0, 0x01, 0x0C, 3, 0]), zero);
      expect(DeviceStatus.decode([1, 8, 0, 0, 0, 0xFF, 0xFF, 3, 0]), zero);
    });

    test('越界取值和长度不对报 FormatException', () {
      expect(() => DeviceStatus.decode([0, 8, 2, 0, 0, 0, 0, 0, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([3, 8, 0, 0, 0, 0, 0, 0, 0]), throwsFormatException,
          reason: 'gain 没有 03');
      expect(() => DeviceStatus.decode([0, 8, 0, 2, 0, 0, 0, 0, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 8, 0, 0, 2, 0, 0, 0, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 8, 0, 0, 0, 0, 0, 6, 0]), throwsFormatException,
          reason: '滤波器只有 00–05');
      expect(() => DeviceStatus.decode([0, 8, 0, 0, 0, 0, 0, 0, 2]), throwsFormatException);
      // 旧的 3、4、6 字节格式、带 EQ 的 8 字节草案都不接受
      expect(() => DeviceStatus.decode([0, 8, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 8, 0, 0, 0, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 8, 0, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 8, 0, 0, 0, 0, 0x0C, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 8, 0, 0, 0, 0, 0, 0, 0, 0]), throwsFormatException);
      expect(() => GainCodec.decodeData([0x02, 0x08]), throwsFormatException);
      expect(() => WorkModeCodec.decodeData([]), throwsFormatException);
      expect(() => LoModeCodec.decodeData([0x01, 0x00]), throwsFormatException);
      expect(() => MuteCodec.decode([0x02]), throwsFormatException);
    });

    test('预留指令码 02、04–0F、17–3F、41–7F 当作未知：不是上报，名称按十六进制显示', () {
      expect(Cmd.isNotify(0x41), isFalse);
      expect(DeviceNotification.decode(0x41, [0x01]), isNull);
      expect(Cmd.name(0x02), '0x02');
      expect(Cmd.name(0x04), '0x04');
      expect(Cmd.name(0x17), '0x17');
      expect(Cmd.name(0x41), '0x41');
      expect(Cmd.name(0x15), 'SET_EQ');
      expect(Cmd.name(0x16), 'SET_FILTER');
      expect(Cmd.name(0x13), 'SET_WORK_MODE');
      expect(Cmd.name(0x94), 'SET_LO_MODE_ACK');
    });

  });
}
