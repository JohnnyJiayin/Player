import 'package:flutter/foundation.dart';

/// 设备上的 10 段图示均衡器（EQ）：10 个频点各自的增益。
///
/// 协议（硬件方 2026-12-10 版，5.9 SET_EQ）每次只设一个频点：频点编号 00–09 + 增益编码，
/// 增益编码 00–18 对应 -12 dB–+12 dB，步进 1 dB（见 `protocol/messages.dart` 的 `EqCodec`）。
/// 协议里没有 EQ 总开关和前级增益。
///
/// 设备只在 GET_STATE / NOTIFY_STATE 里报一组“频点 + 增益”（[EqPoint]），读不到整条曲线，
/// 所以 App 这边的曲线是“已知的各频点”拼起来的，没读到过的频点按 0 dB 显示。
@immutable
class EqSettings {
  const EqSettings({this.bands = _flatBands});

  /// 各频点的中心频率（Hz），从低到高，下标就是协议里的频点编号 00–09。
  static const frequencies = [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

  static const bandCount = 10;
  static const minDb = -12.0;
  static const maxDb = 12.0;
  static const stepDb = 1.0;

  static const _flatBands = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

  /// 全部 0 dB。
  static const flat = EqSettings();

  /// [bandCount] 个频点的增益（dB），顺序同 [frequencies]。不要修改这个列表。
  final List<double> bands;

  /// 曲线是平的（所有频点都是 0 dB）。
  bool get isFlat => bands.every((b) => b == 0);

  /// 吸附到 [stepDb] 并限制在 [minDb]–[maxDb]。
  static double snap(double db) =>
      ((db / stepDb).round() * stepDb).clamp(minDb, maxDb).toDouble();

  /// 频率的显示文字（不带单位）：31、63 … 1K … 16K。
  static String frequencyLabel(int hz) => hz >= 1000 ? '${hz ~/ 1000}K' : '$hz';

  /// 增益的显示文字：+3 dB / 0 dB / -6 dB。
  static String formatDb(double db) {
    final text = db == db.roundToDouble() ? db.toStringAsFixed(0) : db.toStringAsFixed(1);
    return db > 0 ? '+$text dB' : '$text dB';
  }

  /// 把第 [index] 个频点改成 [db]（吸附到步进）。
  EqSettings withBand(int index, double db) {
    RangeError.checkValidIndex(index, bands, 'index');
    return EqSettings(bands: List.unmodifiable([...bands]..[index] = snap(db)));
  }

  /// 套用设备报的一组“频点 + 增益”。
  EqSettings withPoint(EqPoint point) => withBand(point.band, point.db);

  /// 和 [other] 比，增益不同的频点编号（从低到高）。
  List<int> changedBands(EqSettings other) => [
        for (var i = 0; i < bandCount; i++)
          if (bands[i] != other.bands[i]) i,
      ];

  @override
  bool operator ==(Object other) => other is EqSettings && listEquals(other.bands, bands);

  @override
  int get hashCode => Object.hashAll(bands);

  @override
  String toString() => 'EqSettings($bands)';
}

/// 一个频点的增益：SET_EQ 的请求 / 应答（2 字节）。
@immutable
class EqPoint {
  const EqPoint(this.band, this.db);

  /// 频点编号 0–9，对应 [EqSettings.frequencies]。
  final int band;

  /// 增益（dB），-12–+12，步进 1。
  final double db;

  @override
  bool operator ==(Object other) => other is EqPoint && other.band == band && other.db == db;

  @override
  int get hashCode => Object.hash(band, db);

  @override
  String toString() =>
      'EqPoint(${EqSettings.frequencyLabel(EqSettings.frequencies[band])}Hz, ${EqSettings.formatDb(db)})';
}
