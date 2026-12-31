import 'dart:async';

import 'package:bt_remote/protocol/ble_log.dart';
import 'package:bt_remote/protocol/protocol_client.dart';
import 'package:bt_remote/protocol/protocol_transport.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';
import 'package:bt_remote/views/ble_log_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BleLog', () {
    test('只留最近 maxEntries 条，导出一行一条带时间', () {
      final log = BleLog(maxEntries: 2, clock: () => DateTime(2026, 12, 11, 9, 5, 7, 42));
      log
        ..add('一')
        ..add('二')
        ..add('三');
      expect(log.entries.map((e) => e.text), ['二', '三']);
      expect(log.export(), '09:05:07.042 二\n09:05:07.042 三');
      log.clear();
      expect(log.entries, isEmpty);
    });
  });

  group('ProtocolClient 记日志', () {
    test('握手时记下发出和收到的原始字节', () async {
      final dsp = SimulatedDsp();
      final log = BleLog();
      final client = ProtocolClient(dsp, timeout: const Duration(milliseconds: 150), log: log);
      await client.handshake();
      final texts = log.entries.map((e) => e.text).toList();
      expect(texts.first, startsWith('发送 GET_DEVICE_INFO：A5 5A 01 01 01 00'));
      expect(texts.where((t) => t.startsWith('收到：A5 5A 01 00 81')), hasLength(1));
      expect(texts.where((t) => t.startsWith('收到：A5 5A 01 00 83')), hasLength(1));
      await client.close();
      dsp.dispose();
    });

    test('CRC 不对：写出帧里的 CRC 和应有的 CRC（2026-12-11 样机上报的真实数据）', () async {
      final transport = _RawTransport();
      final log = BleLog();
      final client = ProtocolClient(transport, log: log);
      // 固件多算了一个字节：37 是把 01 00 40 06 00 3C 00 01 00 00 后面再加一个 00 算出来的。
      transport.incomingController.add(Uint8List.fromList(
          [0xA5, 0x5A, 0x01, 0x00, 0x40, 0x06, 0x00, 0x3C, 0x00, 0x01, 0x00, 0x00, 0x37, 0xAA, 0x55]));
      await Future<void>.delayed(Duration.zero);
      expect(log.entries.first.text, '收到：A5 5A 01 00 40 06 00 3C 00 01 00 00 37 AA 55');
      expect(
        log.entries.last.text,
        '丢掉一帧 NOTIFY_STATE：CRC 不对：帧里是 37，应为 D3（CRC-8/SMBUS，从版本号算到数据最后一个字节，共 10 字节）',
      );
      await client.close();
      await transport.incomingController.close();
    });

    test('设备不回应答：记下超时', () async {
      final dsp = SimulatedDsp(legacyFirmware: true);
      final log = BleLog();
      final client = ProtocolClient(dsp, timeout: const Duration(milliseconds: 50), log: log);
      await client.handshake();
      expect(log.entries.map((e) => e.text), contains(contains('超时')));
      await client.close();
      dsp.dispose();
    });
  });

  group('BleLogPage', () {
    testWidgets('没数据时显示提示；有数据时最新的在最上面，可复制全部', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      final log = BleLog(clock: () => DateTime(2026, 12, 11, 10));
      await tester.pumpWidget(MaterialApp(
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: BleLogPage(log: log)));
      expect(find.text(BleLogPage.emptyMessage), findsOneWidget);

      log
        ..add('发送 GET_STATE：A5 5A')
        ..add('收到：A5 5A 01 00 83');
      await tester.pump();
      final first = tester.getTopLeft(find.textContaining('收到：A5 5A 01 00 83', findRichText: true));
      final second = tester.getTopLeft(find.textContaining('发送 GET_STATE', findRichText: true));
      expect(first.dy, lessThan(second.dy));

      await tester.tap(find.byTooltip('复制全部'));
      await tester.pump();
      expect(copied.single, log.export());
      expect(find.text(BleLogPage.copiedMessage), findsOneWidget);
    });
  });

  testWidgets('BleLogPage：有调试命令时显示两个按钮，点了发对应指令；没有时不显示', (tester) async {
    final log = BleLog();
    final commands = _FakeCommands();
    await tester.pumpWidget(MaterialApp(
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: BleLogPage(log: log, commands: commands)));
    await tester.tap(find.text('发 GET_DEVICE_INFO'));
    await tester.tap(find.text('发 GET_STATE'));
    expect(commands.calls, ['GET_DEVICE_INFO', 'GET_STATE']);

    await tester.pumpWidget(MaterialApp(
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: BleLogPage(log: log)));
    expect(find.text('发 GET_DEVICE_INFO'), findsNothing);
  });
}

class _FakeCommands implements BleDebugCommands {
  final calls = <String>[];

  @override
  Future<void> debugGetDeviceInfo() async => calls.add('GET_DEVICE_INFO');

  @override
  Future<void> debugGetState() async => calls.add('GET_STATE');
}

/// 设备发什么 App 就收到什么，用来喂真实抓到的字节。
class _RawTransport implements ProtocolTransport {
  final incomingController = StreamController<Uint8List>.broadcast();

  @override
  Stream<Uint8List> get incoming => incomingController.stream;

  @override
  Future<void> write(Uint8List bytes) async {}
}
