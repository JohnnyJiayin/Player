import 'package:flutter/foundation.dart';

import 'crc8.dart';
import 'protocol_constants.dart';

/// 一帧数据（第 3 节）：
///
/// ```
/// A5 5A | 版本 | 序号 | 指令码 | 长度 | 数据 ... | CRC | AA 55
/// ```
@immutable
class Frame {
  Frame({
    required this.seq,
    required this.cmd,
    List<int> payload = const [],
    this.version = Protocol.version,
  }) : payload = Uint8List.fromList(payload) {
    _checkByte(seq, 'seq');
    _checkByte(cmd, 'cmd');
    _checkByte(version, 'version');
    if (payload.length > Protocol.maxPayloadLength) {
      throw ArgumentError.value(payload.length, 'payload.length',
          '数据最长 ${Protocol.maxPayloadLength} 字节');
    }
    for (final b in payload) {
      _checkByte(b, 'payload');
    }
  }

  final int version;
  final int seq;
  final int cmd;
  final Uint8List payload;

  bool get isNotify => seq == Protocol.notifySeq && Cmd.isNotify(cmd);

  /// 编码成一次 BLE 写入要发的字节。
  Uint8List encode() {
    final body = [version, seq, cmd, payload.length, ...payload];
    return Uint8List.fromList(
        [Protocol.header0, Protocol.header1, ...body, crc8(body), Protocol.tail0, Protocol.tail1]);
  }

  /// 解码一个完整的帧，[bytes] 必须正好是一帧；格式或 CRC 不对时抛 [FormatException]。
  ///
  /// BLE 通知一次只带一帧（第 2 节），所以 App 端一般用这个；
  /// 需要从字节流里切帧时用 [FrameDecoder]。
  static Frame decode(List<int> bytes) {
    final events = FrameDecoder().add(bytes);
    if (events.length == 1 && events.single is DecodedFrame) {
      final frame = (events.single as DecodedFrame).frame;
      if (frame.encode().length == bytes.length) return frame;
    }
    throw FormatException('不是一个完整的帧', hex(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is Frame &&
      other.version == version &&
      other.seq == seq &&
      other.cmd == cmd &&
      listEquals(other.payload, payload);

  @override
  int get hashCode => Object.hash(version, seq, cmd, Object.hashAll(payload));

  @override
  String toString() =>
      'Frame(${Cmd.name(cmd)}, seq: $seq, payload: [${hex(payload)}])';

  static void _checkByte(int v, String name) {
    if (v < 0 || v > 0xFF) throw RangeError.range(v, 0, 0xFF, name);
  }
}

/// 字节转成 `A5 5A 01` 这样的十六进制字符串，用于日志和测试。
String hex(Iterable<int> bytes) => bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
    .join(' ');

/// [FrameDecoder] 产出的事件。
sealed class DecodeEvent {
  const DecodeEvent();
}

/// 解出一个 CRC 正确的帧。
class DecodedFrame extends DecodeEvent {
  const DecodedFrame(this.frame);
  final Frame frame;
}

/// 帧头和长度都对，但 CRC 错或帧尾不是 `AA 55`。设备端据此回 ERROR 帧，并尽量带回原序号（第 7.1 节）。
class CorruptedFrame extends DecodeEvent {
  const CorruptedFrame({
    required this.seq,
    required this.cmd,
    this.bytes = const [],
    this.receivedCrc = 0,
    this.expectedCrc = 0,
    this.tailOk = true,
  });

  /// 从损坏的帧里读到的序号，不一定可信。
  final int seq;
  final int cmd;

  /// 按长度字节切出来的整帧（联调日志用）。
  final List<int> bytes;

  /// 帧里带的 CRC，和按版本号到数据最后一个字节算出来的 CRC。
  final int receivedCrc;
  final int expectedCrc;

  /// 帧尾是不是 `AA 55`。
  final bool tailOk;

  bool get crcOk => receivedCrc == expectedCrc;
}

/// 从字节流里切出完整的帧（第 2 节：模块到 DSP 的串口可能拆分或合并数据）。
///
/// 规则：找帧头 `A5 5A` → 读长度 → 等够整帧 → 校验 CRC 和帧尾 `AA 55`。
/// 长度超出上限、CRC 错或帧尾不对时，丢掉当前帧头的第一个字节，从下一个字节重新找帧头。
class FrameDecoder {
  final List<int> _buf = [];

  /// 缓冲区里还没组成完整帧的字节数。
  int get pendingBytes => _buf.length;

  void reset() => _buf.clear();

  /// 喂入新收到的字节，返回这次能切出的所有事件。
  List<DecodeEvent> add(List<int> bytes) {
    _buf.addAll(bytes);
    final events = <DecodeEvent>[];
    while (true) {
      final start = _findHeader();
      if (start < 0) {
        // 没有帧头：只保留最后一个可能是半个帧头的字节。
        final keepLast = _buf.isNotEmpty && _buf.last == Protocol.header0;
        _buf.clear();
        if (keepLast) _buf.add(Protocol.header0);
        break;
      }
      if (start > 0) _buf.removeRange(0, start);

      // 帧头(2) + 版本 + 序号 + 指令码 + 长度 = 6 字节后才能知道整帧长度。
      if (_buf.length < 6) break;
      final len = _buf[5];
      if (len > Protocol.maxPayloadLength) {
        _buf.removeAt(0);
        continue;
      }
      final total = Protocol.frameOverhead + len;
      if (_buf.length < total) break;

      // 帧头(2) | 版本 … 数据 | CRC | 帧尾(2)
      final body = _buf.sublist(2, total - 3);
      final tailOk = _buf[total - 2] == Protocol.tail0 && _buf[total - 1] == Protocol.tail1;
      final expected = crc8(body);
      if (tailOk && expected == _buf[total - 3]) {
        events.add(DecodedFrame(Frame(
          version: body[0],
          seq: body[1],
          cmd: body[2],
          payload: body.sublist(4),
        )));
        _buf.removeRange(0, total);
      } else {
        events.add(CorruptedFrame(
          seq: _buf[3],
          cmd: _buf[4],
          bytes: _buf.sublist(0, total),
          receivedCrc: _buf[total - 3],
          expectedCrc: expected,
          tailOk: tailOk,
        ));
        _buf.removeAt(0);
      }
    }
    return events;
  }

  int _findHeader() {
    for (var i = 0; i + 1 < _buf.length; i++) {
      if (_buf[i] == Protocol.header0 && _buf[i + 1] == Protocol.header1) {
        return i;
      }
    }
    return -1;
  }
}
