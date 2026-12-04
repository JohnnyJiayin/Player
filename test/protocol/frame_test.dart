import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/output_mode.dart';
import 'package:bt_remote/protocol/crc8.dart';
import 'package:bt_remote/protocol/frame.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> bytes(String hexString) => [
      for (final s in hexString.split(' ')) int.parse(s, radix: 16),
    ];

/// 协议文档 v0.2 里的全部示例帧。文档改了示例，这里同步改。
///
/// 3.2 节的两帧文档里只有文字说明（音量 8，序号 05），字节是按第 3 节算出来的。
const docVectors = <String, String>{
  '3.2 SET_VOLUME 8 请求': 'A5 5A 01 05 11 01 08 C8',
  '3.2 SET_VOLUME 应答': 'A5 5A 01 05 91 02 00 08 6A',
  '5.1 GET_DEVICE_INFO 请求': 'A5 5A 01 01 01 00 68',
  '5.1 GET_DEVICE_INFO 应答': 'A5 5A 01 01 81 06 00 01 01 01 00 00 6E',
  '5.2 GET_STATE 请求': 'A5 5A 01 02 03 00 FF',
  '5.2 GET_STATE 应答': 'A5 5A 01 02 83 04 00 01 08 00 71',
  '5.3 SET_GAIN H 请求': 'A5 5A 01 06 10 01 02 AF',
  '5.3 SET_GAIN 应答': 'A5 5A 01 06 90 02 00 02 EC',
  '6.1 NOTIFY_STATE': 'A5 5A 01 00 40 03 03 0A 00 12',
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

    test('3.2：音量 8，序号 05 编出来就是文档里的字节；应答解出音量 8', () {
      final f = Frame(seq: 0x05, cmd: Cmd.setVolume, payload: [8]);
      expect(hex(f.encode()), docVectors['3.2 SET_VOLUME 8 请求']);
      final ack = Frame.decode(bytes(docVectors['3.2 SET_VOLUME 应答']!));
      expect(ack.cmd, Cmd.responseOf(Cmd.setVolume));
      expect(ack.payload.first, 0x00);
      expect(VolumeCodec.decode(ack.payload.sublist(1)), 8);
    });

    test('5.1 应答：Forms，协议 1，固件 1.0.0', () {
      final f = Frame.decode(bytes(docVectors['5.1 GET_DEVICE_INFO 应答']!));
      expect(f.payload.first, 0x00);
      final info = DeviceInfo.decode(f.payload.sublist(1));
      expect(info.model, DeviceModel.forms);
      expect(info.protocolVersion, 1);
      expect(info.firmware, const FirmwareVersion(1, 0, 0));
    });

    test('5.2 应答：增益 M、音量 8、未静音（4 个字段，没有电量）', () {
      final f = Frame.decode(bytes(docVectors['5.2 GET_STATE 应答']!));
      expect(f.payload, hasLength(4));
      expect(
        StateCodec.decode(f.payload.sublist(1)),
        const DeviceState(outputMode: OutputMode.mid, volume: 8, isMuted: false),
      );
    });

    test('5.3 应答：切到增益 H，应答里没有音量', () {
      final f = Frame.decode(bytes(docVectors['5.3 SET_GAIN 应答']!));
      expect(f.payload, [0x00, 0x02]);
      expect(GainAckCodec.decode(f.payload.sublist(1)), OutputMode.high);
    });

    test('6.1 上报：LO 输出、音量 10、未静音', () {
      final f = Frame.decode(bytes(docVectors['6.1 NOTIFY_STATE']!));
      expect(f.isNotify, isTrue);
      final n = DeviceNotification.decode(f.cmd, f.payload) as StateChanged;
      expect(n.state,
          const DeviceState(outputMode: OutputMode.lineOut, volume: 10, isMuted: false));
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
    final a = bytes(docVectors['3.2 SET_VOLUME 8 请求']!);
    final b = bytes(docVectors['5.3 SET_GAIN H 请求']!);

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
    test('输出模式编码和文档一致：L=00 M=01 H=02 LO=03', () {
      expect(OutputMode.values.map(OutputModeCodec.encode), [0, 1, 2, 3]);
      for (final g in OutputMode.values) {
        expect(OutputModeCodec.decode(OutputModeCodec.encode(g)), g);
      }
      expect(() => OutputModeCodec.decode(4), throwsFormatException);
    });

    test('音量 0–16 级：00 和 10（16）都合法，11（17）报错', () {
      expect(StateCodec.decode([0, 0x00, 0]).volume, 0);
      expect(StateCodec.decode([0, 0x10, 0]).volume, 16);
      expect(() => StateCodec.decode([0, 0x11, 0]), throwsFormatException);
      expect(VolumeCodec.decode([0x10]), 16);
      expect(() => VolumeCodec.decode([0x11]), throwsFormatException);
    });

    test('DeviceState 编码后再解码不变', () {
      const s = DeviceState(outputMode: OutputMode.lineOut, volume: 16, isMuted: true);
      expect(StateCodec.encode(s), [0x03, 0x10, 0x01]);
      expect(StateCodec.decode(StateCodec.encode(s)), s);
    });

    test('越界取值和长度不对报 FormatException', () {
      expect(() => StateCodec.decode([0, 8, 2]), throwsFormatException);
      expect(() => StateCodec.decode([4, 8, 0]), throwsFormatException);
      // v0.1 的 5 字节格式（带电量、充电）不再接受
      expect(() => StateCodec.decode([0, 8, 0, 85, 0]), throwsFormatException);
      expect(() => GainAckCodec.decode([0x02, 0x08]), throwsFormatException);
      expect(() => MuteCodec.decode([0x02]), throwsFormatException);
    });

    test('v0.2 的预留指令码 02、41 当作未知：不是上报，名称按十六进制显示', () {
      expect(Cmd.isNotify(0x41), isFalse);
      expect(DeviceNotification.decode(0x41, [0x01]), isNull);
      expect(Cmd.name(0x02), '0x02');
    });

    test('固件版本比较', () {
      expect(const FirmwareVersion(1, 0, 9) < const FirmwareVersion(1, 1, 0), isTrue);
      expect(const FirmwareVersion(2, 0, 0) < const FirmwareVersion(1, 9, 9), isFalse);
      expect(const FirmwareVersion(1, 2, 3).toString(), '1.2.3');
    });
  });
}
