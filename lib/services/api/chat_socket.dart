import 'dart:async';

import 'package:web_socket_channel/web_socket_channel.dart';

/// 聊天用的 WebSocket 连接。抽出来是为了在测试里替换成假的。
abstract class ChatSocket {
  /// 服务端发来的文本帧；连接关闭时结束。
  Stream<dynamic> get stream;

  void send(String data);

  Future<void> close();

  /// 关闭码，例如 4401（访问令牌无效）。连接还开着时为 null。
  int? get closeCode;
}

/// 建立连接；连不上时抛异常。
typedef ChatSocketConnector = Future<ChatSocket> Function(Uri uri);

Future<ChatSocket> connectWebSocket(Uri uri) async {
  final channel = WebSocketChannel.connect(uri);
  await channel.ready;
  return _ChannelSocket(channel);
}

class _ChannelSocket implements ChatSocket {
  _ChannelSocket(this._channel);

  final WebSocketChannel _channel;

  @override
  Stream<dynamic> get stream => _channel.stream;

  @override
  void send(String data) => _channel.sink.add(data);

  @override
  Future<void> close() async => _channel.sink.close();

  @override
  int? get closeCode => _channel.closeCode;
}
