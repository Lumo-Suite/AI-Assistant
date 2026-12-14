import 'agenda.dart';

enum ActionKind {
  brief('日程简报'),
  move('重排逾期事项'),
  mail('起草邮件'),
  map('查地点'),
  hotel('找酒店'),
  flight('查航班'),
  split('费用分摊'),
  money('个人财务'),
  tasks('整理待办'),
  ask('交给电脑助理');

  const ActionKind(this.title);
  final String title;
}

ActionKind route(String input) {
  final text = input.trim();
  if (RegExp('逾期|积压').hasMatch(text) && RegExp('改|移|推迟|重排|挪').hasMatch(text)) {
    return ActionKind.move;
  }
  if (RegExp('分摊|平摊|均摊|AA', caseSensitive: false).hasMatch(text)) {
    return ActionKind.split;
  }
  if (RegExp(r'信用卡|订阅|续费|还款|资产|负债|账单|发票|记账|财务|预算|收入|支出|花了|\d+元|\d+\s+元')
      .hasMatch(text)) {
    return ActionKind.money;
  }
  if (RegExp('发邮件|写邮件|回邮件|起草邮件|邮件草稿|写封邮件').hasMatch(text)) {
    return ActionKind.mail;
  }
  if (RegExp('地图|导航|路线|查地点').hasMatch(text)) return ActionKind.map;
  if (RegExp('找酒店|查酒店|订酒店|住宿|酒店预订').hasMatch(text)) return ActionKind.hotel;
  if (RegExp('机票|航班').hasMatch(text)) return ActionKind.flight;
  if (RegExp('日程|安排|简报|有什么事|待办有哪些').hasMatch(text)) return ActionKind.brief;
  if (RegExp('待办|提醒我|记下').hasMatch(text)) return ActionKind.tasks;
  return ActionKind.ask;
}

int parseCents(String total) {
  final parts = RegExp(r'^(\d{1,9})(?:\.(\d{1,2}))?$').firstMatch(total.trim());
  if (parts == null) throw const FormatException('请填写正数金额，最多两位小数');
  final cents =
      int.parse(parts[1]!) * 100 + int.parse((parts[2] ?? '').padRight(2, '0'));
  if (cents <= 0) throw const FormatException('金额应大于 0');
  return cents;
}

String yuan(int cents) =>
    "${cents < 0 ? '-' : ''}${cents.abs() ~/ 100}.${(cents.abs() % 100).toString().padLeft(2, '0')}";
String splitAmount(String total, String people) {
  final count = int.tryParse(people.trim());
  if (count == null || count < 2 || count > 999) {
    throw const FormatException('人数需为 2 至 999 的整数');
  }
  final cents = parseCents(total);
  final each = cents ~/ count, extra = cents % count;
  String amount(int n) => '${n ~/ 100}.${(n % 100).toString().padLeft(2, '0')}';
  return extra == 0
      ? '每人 ${amount(each)} 元'
      : '$extra 人各付 ${amount(each + 1)} 元，${count - extra} 人各付 ${amount(each)} 元';
}

String isoDay(DateTime d) => d.toIso8601String().substring(0, 10);

Uri destination(
  ActionKind kind, {
  required String value,
  String detail = '',
  String body = '',
  required DateTime start,
  required DateTime end,
  required DateTime now,
}) {
  final main = value.trim();
  if (main.isEmpty) throw const FormatException('请补全信息');
  switch (kind) {
    case ActionKind.mail:
      if (!RegExp(r'^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$')
              .hasMatch(main) ||
          detail.contains(RegExp(r'[\r\n]'))) {
        throw const FormatException('请检查收件地址和主题');
      }
      return Uri(
        scheme: 'mailto',
        path: main,
        query:
            'subject=${Uri.encodeComponent(detail)}&body=${Uri.encodeComponent(body)}',
      );
    case ActionKind.map:
      return Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': main,
      });
    case ActionKind.hotel:
      if (start.isBefore(day(now)) || !end.isAfter(start)) {
        throw const FormatException('入住日期不能早于今天，退房应晚于入住');
      }
      return Uri.https('www.booking.com', '/searchresults.zh-cn.html', {
        'ss': main,
        'checkin': isoDay(start),
        'checkout': isoDay(end),
        'group_adults': '1',
        'no_rooms': '1',
      });
    case ActionKind.flight:
      if (start.isBefore(day(now)) ||
          detail.trim().isEmpty ||
          main == detail.trim()) {
        throw const FormatException('请检查出发地、目的地和出发日期');
      }
      return Uri.https('www.google.com', '/travel/flights', {
        'q': '$main 到 ${detail.trim()} ${isoDay(start)} 单程航班',
        'hl': 'zh-CN',
      });
    default:
      throw const FormatException('不支持该操作');
  }
}
