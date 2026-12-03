import 'package:bt_remote/models/gain_level.dart';
import 'package:bt_remote/protocol/crc8.dart';
import 'package:bt_remote/protocol/frame.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> bytes(String hexString) => [
      for (final s in hexString.split(' ')) int.parse(s, radix: 16),
    ];

/// 协议文档 v0.1 里的全部示例帧。文档改了示例，这里同步改。
const docVectors = <String, String>{
  '3.2 SET_VOLUME 60 请求': 'A5 5A 01 05 11 01 3C 44',
  '3.2 SET_VOLUME 应答': 'A5 5A 01 05 91 02 00 3C E6',
  '5.1 GET_DEVICE_INFO 请求': 'A5 5A 01 01 01 00 68',
  '5.1 GET_DEVICE_INFO 应答': 'A5 5A 01 01 81 06 00 01 01 01 00 00 6E',
  '5.3 GET_STATE 请求': 'A5 5A 01 02 03 00 FF',
  '5.3 GET_STATE 应答': 'A5 5A 01 02 83 06 00 01 32 00 55 00 76',
  '5.4 SET_GAIN H 请求': 'A5 5A 01 06 10 01 02 AF',
  '5.4 SET_GAIN 应答': 'A5 5A 01 06 90 03 00 02 3C 28',
  '6.1 NOTIFY_STATE': 'A5 5A 01 00 40 03 03 28 00 96',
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

    test('3.2：音量 60，序号 05 编出来就是文档里的字节', () {
      final f = Frame(seq: 0x05, cmd: Cmd.setVolume, payload: [60]);
      expect(hex(f.encode()), docVectors['3.2 SET_VOLUME 60 请求']);
    });

    test('5.1 应答：Forms，协议 1，固件 1.0.0', () {
      final f = Frame.decode(bytes(docVectors['5.1 GET_DEVICE_INFO 应答']!));
      expect(f.payload.first, 0x00);
      final info = DeviceInfo.decode(f.payload.sublist(1));
      expect(info.model, DeviceModel.forms);
      expect(info.protocolVersion, 1);
      expect(info.firmware, const FirmwareVersion(1, 0, 0));
    });

    test('5.3 应答：M 档、音量 50、未静音、电量 85%、未充电', () {
      final f = Frame.decode(bytes(docVectors['5.3 GET_STATE 应答']!));
      expect(
        DeviceStatus.decode(f.payload.sublist(1)),
        const DeviceStatus(
          gain: GainLevel.mid,
          volume: 50,
          isMuted: false,
          battery: 85,
          isCharging: false,
        ),
      );
    });

    test('5.4 应答：H 档、音量 60', () {
      final f = Frame.decode(bytes(docVectors['5.4 SET_GAIN 应答']!));
      expect(GainResult.decode(f.payload.sublist(1)),
          const GainResult(gain: GainLevel.high, volume: 60));
    });

    test('6.1 上报：LO 档、音量 40、未静音', () {
      final f = Frame.decode(bytes(docVectors['6.1 NOTIFY_STATE']!));
      expect(f.isNotify, isTrue);
      final n = DeviceNotification.decode(f.cmd, f.payload) as StateChanged;
      expect(n.state.gain, GainLevel.lo);
      expect(n.state.volume, 40);
      expect(n.state.isMuted, isFalse);
    });
  });

  group('Frame', () {
    test('最长 20 字节：数据最多 13 字节', () {
      final f = Frame(seq: 1, cmd: 0x02, payload: List.filled(13, 0x41));
      expect(f.encode().length, Protocol.maxFrameLength);
      expect(() => Frame(seq: 1, cmd: 0x02, payload: List.filled(14, 0)),
          throwsArgumentError);
    });

    test('字节越界报错', () {
      expect(() => Frame(seq: 256, cmd: 1), throwsRangeError);
      expect(() => Frame(seq: 1, cmd: 1, payload: [300]), throwsRangeError);
    });

    test('decode 拒绝 CRC 错误、多余字节和不完整的帧', () {
      final good = bytes(docVectors['5.1 GET_DEVICE_INFO 请求']!);
      expect(() => Frame.decode([...good.take(good.length - 1), 0x00]),
          throwsFormatException);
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
      final bad = [...a.take(a.length - 1), a.last ^ 0xFF];
      final events = FrameDecoder().add([...bad, ...b]);
      expect(events.first, isA<CorruptedFrame>());
      expect((events.first as CorruptedFrame).seq, 0x05);
      expect(frames(events), [Frame.decode(b)]);
    });

    test('长度字段超过 13：当作噪声丢掉，重新找帧头', () {
      final events = FrameDecoder().add([0xA5, 0x5A, 0x01, 0x01, 0x01, 0x20, ...b]);
      expect(frames(events), [Frame.decode(b)]);
      expect(events.whereType<CorruptedFrame>(), isEmpty);
    });
  });

  group('数据解码', () {
    test('增益编码和文档一致：L=00 M=01 H=02 LO=03', () {
      expect(GainLevel.values.map(GainCodec.encode), [0, 1, 2, 3]);
      for (final g in GainLevel.values) {
        expect(GainCodec.decode(GainCodec.encode(g)), g);
      }
      expect(() => GainCodec.decode(4), throwsFormatException);
    });

    test('电量和充电 FF 表示未知', () {
      final s = DeviceStatus.decode([0, 10, 1, 0xFF, 0xFF]);
      expect(s.battery, isNull);
      expect(s.isCharging, isNull);
      expect(s.encode(), [0, 10, 1, 0xFF, 0xFF]);
    });

    test('越界取值报 FormatException', () {
      expect(() => DeviceStatus.decode([0, 101, 0, 50, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 50, 2, 50, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 50, 0, 101, 0]), throwsFormatException);
      expect(() => DeviceStatus.decode([0, 50, 0]), throwsFormatException);
    });

    test('序列号：1–12 个 ASCII 可见字符', () {
      expect(SerialCodec.decode('BTP-2405-001'.codeUnits), 'BTP-2405-001');
      expect(() => SerialCodec.decode(const []), throwsFormatException);
      expect(() => SerialCodec.decode(List.filled(13, 0x41)), throwsFormatException);
      expect(() => SerialCodec.decode([0x41, 0x00]), throwsFormatException);
    });

    test('固件版本比较', () {
      expect(const FirmwareVersion(1, 0, 9) < const FirmwareVersion(1, 1, 0), isTrue);
      expect(const FirmwareVersion(2, 0, 0) < const FirmwareVersion(1, 9, 9), isFalse);
      expect(const FirmwareVersion(1, 2, 3).toString(), '1.2.3');
    });
  });
}
