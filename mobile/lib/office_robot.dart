import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'response_bytes.dart';

enum OfficeRobot {
  feishu('飞书', 'https://open.feishu.cn/open-apis/bot/v2/hook/', 18000),
  ding('钉钉', 'https://oapi.dingtalk.com/robot/send?access_token=', 18000),
  wecom('企业微信', 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=', 2048);

  const OfficeRobot(this.label, this.prefix, this.limit);
  final String label, prefix;
  final int limit;
}

enum RobotReceipt {
  accepted('平台已受理，请在目标群核对'),
  rejected('平台拒绝，请核对机器人设置和安全规则'),
  uncertain('发送结果未知，请先在目标群核实，避免重复发送');

  const RobotReceipt(this.label);
  final String label;
}

class RobotMessage {
  RobotMessage(this.robot, String address, String secret, this.text)
    : _url = address.trim(),
      _secret = secret.trim() {
    if (!_url.startsWith(robot.prefix) ||
        !RegExp(r'^[a-zA-Z0-9_-]{20,128}$')
            .hasMatch(_url.substring(robot.prefix.length))) {
      throw FormatException('请核对${robot.label}机器人地址');
    }
    if (_secret.isNotEmpty &&
        (robot == OfficeRobot.wecom ||
            !RegExp(r'^[A-Za-z0-9_+=/-]{8,256}$').hasMatch(_secret))) {
      throw const FormatException('请核对加签密钥');
    }
    if (text.trim().isEmpty || utf8.encode(text).length > robot.limit) {
      throw FormatException('正文不能为空或超过 ${robot.limit} 字节');
    }
    if (RegExp(
      r'<\s*at\b|\[atall\]|[\u202a-\u202e\u2066-\u2069\x00-\x08\x0b\x0c\x0e-\x1f]',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw const FormatException('请移除群提醒标签或不可见控制字符');
    }
  }
  final OfficeRobot robot;
  final String _url, _secret, text;
  bool _sent = false;
  String get target =>
      '${robot.label} · ${Uri.parse(_url).host} · 尾号 ${_url.substring(_url.length - 4)}';
  String get fingerprint =>
      sha256.convert(utf8.encode(_url)).toString().substring(0, 12);

  Future<RobotReceipt> send(http.Client client, DateTime now) async {
    if (_sent) throw StateError('本次确认已使用');
    _sent = true;
    final feishu = robot == OfficeRobot.feishu;
    final body = <String, dynamic>{
      (feishu ? 'msg_type' : 'msgtype'): 'text',
      (feishu ? 'content' : 'text'): {(feishu ? 'text' : 'content'): text},
    };
    var uri = Uri.parse(_url);
    if (_secret.isNotEmpty) {
      final ms = now.millisecondsSinceEpoch;
      final stamp = feishu ? ms ~/ 1000 : ms;
      final signed = utf8.encode('$stamp\n$_secret');
      final signature = base64Encode(
        Hmac(
          sha256,
          feishu ? signed : utf8.encode(_secret),
        ).convert(feishu ? const <int>[] : signed).bytes,
      );
      if (feishu) {
        body['timestamp'] = stamp.toString();
        body['sign'] = signature;
      } else {
        uri = uri.replace(
          queryParameters: {
            ...uri.queryParameters,
            'timestamp': stamp.toString(),
            'sign': signature,
          },
        );
      }
    }
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json; charset=utf-8'
      ..bodyBytes = utf8.encode(jsonEncode(body));
    try {
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      final bytes = await responseBytes(response.stream, 65536);
      if (response.statusCode != 200) return RobotReceipt.uncertain;
      final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final code = feishu
          ? data['code'] ?? data['StatusCode']
          : data['errcode'];
      if (code is! int ||
          feishu &&
              data.containsKey('StatusCode') &&
              data['StatusCode'] != code) {
        return RobotReceipt.uncertain;
      }
      return code == 0 ? RobotReceipt.accepted : RobotReceipt.rejected;
    } catch (_) {
      return RobotReceipt.uncertain;
    }
  }
}
