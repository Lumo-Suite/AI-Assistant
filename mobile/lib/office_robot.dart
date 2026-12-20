import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:http/http.dart' as http;

import 'response_bytes.dart';

enum OfficeRobot {
  feishu('飞书', 'https://open.feishu.cn/open-apis/bot/v2/hook/', 18000),
  ding('钉钉', 'https://oapi.dingtalk.com/robot/send?access_token=', 18000),
  wecom('企业微信', 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=', 2048),
  slack('Slack', 'https://hooks.slack.com/services/', 18000),
  teams('Microsoft Teams', 'https://', 18000);

  const OfficeRobot(this.label, this.prefix, this.limit);
  final String label, prefix;
  final int limit;

  bool get supportsSigning => this == feishu || this == ding;

  bool accepts(String address) {
    if (!address.startsWith(prefix) || address.length > 2048) return false;
    final rest = address.substring(prefix.length);
    if (this == slack) {
      return RegExp(r'^T[A-Z0-9]{8,31}/B[A-Z0-9]{8,31}/[a-zA-Z0-9_-]{20,128}$')
          .hasMatch(rest);
    }
    if (this != teams) return RegExp(r'^[a-zA-Z0-9_-]{20,128}$').hasMatch(rest);
    // Only the signed Power Automate Teams trigger, without tenant OAuth.
    if (!RegExp(
      r'^[a-z0-9-]{1,63}\.[a-z0-9-]{1,32}\.environment\.api\.powerplatform\.com(:443)?'
      r'/powerautomate/automations/direct/workflows/[a-fA-F0-9]{32}'
      r'/triggers/manual/paths/invoke\?[A-Za-z0-9_./%=&-]+$',
    ).hasMatch(rest)) {
      return false;
    }
    final uri = Uri.tryParse(address);
    if (uri == null || uri.query.split('&').length != 4) return false;
    try {
      final query = uri.queryParameters;
      return query['api-version'] == '1' &&
          query['sp'] == '/triggers/manual/run' &&
          query['sv'] == '1.0' &&
          RegExp(r'^[A-Za-z0-9_-]{32,128}$').hasMatch(query['sig'] ?? '');
    } on FormatException {
      return false;
    }
  }
}

enum RobotReceipt {
  accepted('平台已受理，请在目标群核对'),
  queued('工作流已受理，尚未确认投递。请核对 Teams 频道和运行记录'),
  rejected('平台拒绝，请核对机器人设置和安全规则'),
  uncertain('发送结果未知，请先在目标群核实，避免重复发送');

  const RobotReceipt(this.label);
  final String label;
}

class RobotMessage {
  RobotMessage(this.robot, String address, String secret, this.text)
    : _url = address.trim(),
      _secret = secret.trim() {
    if (!robot.accepts(_url)) {
      if (robot == OfficeRobot.teams) {
        throw const FormatException(
          '请核对 Teams Workflows 的 Power Platform 签名地址（Anyone）',
        );
      }
      throw FormatException('请核对${robot.label}机器人地址');
    }
    if (_secret.isNotEmpty &&
        (!robot.supportsSigning ||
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
    if (robot == OfficeRobot.slack) {
      _payload = _slackBody(text);
    } else if (robot == OfficeRobot.teams) {
      _payload = _teamsBody(text);
      if (utf8.encode(jsonEncode(_payload)).length > 27000) {
        throw const FormatException('Teams 卡片过大，请缩短正文');
      }
    }
  }
  final OfficeRobot robot;
  final String _url, _secret, text;
  Map<String, dynamic>? _payload;
  bool _sent = false;
  String get target {
    final uri = Uri.parse(_url);
    if (robot == OfficeRobot.teams) {
      final id = uri.pathSegments[4];
      return 'Microsoft Teams · 工作流尾号 ${id.substring(id.length - 6)}';
    }
    if (robot == OfficeRobot.slack) {
      return 'Slack · ${uri.pathSegments[1]} · ${uri.pathSegments[2]}';
    }
    return '${robot.label} · ${uri.host} · 尾号 ${_url.substring(_url.length - 4)}';
  }

  String get fingerprint =>
      sha256.convert(utf8.encode(_url)).toString().substring(0, 12);

  Future<RobotReceipt> send(http.Client client, DateTime now) async {
    if (_sent) throw StateError('本次确认已使用');
    _sent = true;
    final feishu = robot == OfficeRobot.feishu;
    final body =
        _payload ??
        <String, dynamic>{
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
      if (robot == OfficeRobot.slack || robot == OfficeRobot.teams) {
        if (const {
          400,
          401,
          403,
          404,
          410,
          413,
          429,
        }.contains(response.statusCode)) {
          return RobotReceipt.rejected;
        }
        if (robot == OfficeRobot.slack &&
            response.statusCode == 200 &&
            utf8.decode(bytes).trim() == 'ok') {
          return RobotReceipt.accepted;
        }
        if (robot == OfficeRobot.teams &&
            response.statusCode == 202 &&
            utf8.decode(bytes).trim().isEmpty) {
          return RobotReceipt.queued;
        }
        return RobotReceipt.uncertain;
      }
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

Map<String, dynamic> _slackBody(String text) {
  // Keep the entire report in one request. Never split a grapheme or an entity.
  final blocks = <Map<String, dynamic>>[];
  final section = StringBuffer();
  void flush() {
    blocks.add({
      'type': 'section',
      'text': {
        'type': 'plain_text',
        'text': section.toString(),
        'emoji': false,
      },
    });
    section.clear();
  }

  for (final char in text.characters) {
    final escaped = char
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
    if (escaped.length > 3000) throw const FormatException('Slack 单个字符过长');
    if (section.length + escaped.length > 3000) flush();
    section.write(escaped);
  }
  flush();
  return {
    'blocks': blocks,
    'unfurl_links': false,
    'unfurl_media': false,
    'mrkdwn': false,
  };
}

Map<String, dynamic> _teamsBody(String text) => {
  'type': 'message',
  'attachments': [
    {
      'contentType': 'application/vnd.microsoft.card.adaptive',
      'contentUrl': null,
      'content': {
        'type': 'AdaptiveCard',
        'version': '1.2',
        'body': [
          {
            'type': 'RichTextBlock',
            'inlines': [
              {'type': 'TextRun', 'text': text},
            ],
          },
        ],
      },
    },
  ],
};
