/// CRC-8/SMBUS：多项式 0x07，初始值 0x00，不反转，结果不异或（第 3.1 节）。
///
/// 校验值：`crc8('123456789'.codeUnits) == 0xF4`。
int crc8(Iterable<int> data) {
  var crc = 0x00;
  for (final byte in data) {
    crc ^= byte & 0xFF;
    for (var b = 0; b < 8; b++) {
      crc = (crc & 0x80) != 0 ? ((crc << 1) ^ 0x07) & 0xFF : (crc << 1) & 0xFF;
    }
  }
  return crc;
}
