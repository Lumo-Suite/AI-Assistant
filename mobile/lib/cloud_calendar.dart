import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:http/http.dart' as http;

import 'agenda.dart';
import 'microsoft_access.dart';
import 'office_calendar.dart';

enum CalendarProvider {
  google('Google Calendar', 'https://myaccount.google.com/connections'),
  microsoft('Microsoft 365', 'https://myapplications.microsoft.com/');

  const CalendarProvider(this.label, this.permissions);
  final String label, permissions;
}

const googleEndpoints = AuthorizationServiceConfiguration(
  authorizationEndpoint: 'https://accounts.google.com/o/oauth2/v2/auth',
  tokenEndpoint: 'https://oauth2.googleapis.com/token',
);

Future<({String id, String redirect})> googleAppleClient() async {
  final scheme = await officeChannel.invokeMethod<String>(
    'googleCalendarScheme',
  );
  final suffix = RegExp(
    r'^com\.googleusercontent\.apps\.([0-9]+-[a-zA-Z0-9_-]+)$',
  ).firstMatch(scheme ?? '')?.group(1);
  if (suffix == null) throw const FormatException('当前构建尚未配置 Google 应用 ID');
  return (
    id: '$suffix.apps.googleusercontent.com',
    redirect: '$scheme:/oauthredirect',
  );
}

Future<CloudCalendar> connectCalendar(CalendarProvider provider) async {
  final google = provider == CalendarProvider.google;
  String? token;
  try {
    if (google && defaultTargetPlatform == TargetPlatform.android) {
      token = await officeChannel.invokeMethod<String>('googleCalendar');
    } else {
      var id = microsoftClientId, redirect = microsoftRedirect;
      if (google) {
        final client = await googleAppleClient();
        id = client.id;
        redirect = client.redirect;
      } else if (id.isEmpty) {
        throw const FormatException('当前构建尚未配置 Microsoft 应用 ID');
      }
      final response = await const FlutterAppAuth().authorizeAndExchangeCode(
        AuthorizationTokenRequest(
          id,
          redirect,
          promptValues: const ['select_account'],
          externalUserAgent:
              ExternalUserAgent.ephemeralAsWebAuthenticationSession,
          serviceConfiguration: google ? googleEndpoints : microsoftEndpoints,
          scopes: google
              ? const [
                  'https://www.googleapis.com/auth/calendar.calendarlist.readonly',
                  'https://www.googleapis.com/auth/calendar.events.readonly',
                ]
              : const ['https://graph.microsoft.com/Calendars.ReadBasic'],
        ),
      );
      token = response.accessToken;
    }
  } on FlutterAppAuthUserCancelledException {
    throw const FormatException('已取消日历授权');
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('未获得日历授权，请检查账号、应用配置和系统服务');
  }
  if (token == null || token.isEmpty) throw const FormatException('未获得日历授权');
  return CloudCalendar(provider, token);
}

const _incomplete = FormatException('日历数据不完整，请刷新后再查看空档');

class CloudCalendar {
  CloudCalendar(this.provider, this._access, {http.Client? client})
    : _client = client ?? http.Client();
  final CalendarProvider provider;
  final http.Client _client;
  String _access;
  bool get _google => provider == CalendarProvider.google;
  bool get closed => _access.isEmpty;

  void close() {
    _access = '';
    _client.close();
  }

  Uri _endpoint(List<String> segments, Map<String, String> query) => Uri(
    scheme: 'https',
    host: _google ? 'www.googleapis.com' : 'graph.microsoft.com',
    pathSegments: [
      if (_google) ...['calendar', 'v3'] else ...['v1.0', 'me'],
      ...segments,
    ],
    queryParameters: query,
  );

  Future<Map<String, dynamic>> _page(Uri url) async {
    if (closed) throw const FormatException('请重新连接日历');
    final request = http.Request('GET', url)..followRedirects = false;
    request.headers['Authorization'] = 'Bearer $_access';
    if (!_google) request.headers['Prefer'] = 'outlook.timezone="UTC"';
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      if ([401, 403].contains(response.statusCode)) {
        close();
        throw const FormatException('日历授权失效或权限不足，请重新连接');
      }
      if (response.statusCode == 429) {
        throw const FormatException('日历请求频繁，请稍后重试');
      }
      throw const FormatException('日历服务暂不可用，请稍后重试');
    }
    final data = <int>[];
    await for (final chunk in response.stream) {
      if (closed || data.length + chunk.length > 2000000) throw _incomplete;
      data.addAll(chunk);
    }
    try {
      return jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
    } catch (_) {
      throw _incomplete;
    }
  }

  Future<List<Map>> _pages(Uri first) async {
    final rows = <Map>[];
    final seen = <Uri>{};
    var url = first;
    while (true) {
      if (seen.length >= 20 || !seen.add(url)) throw _incomplete;
      final page = await _page(url).timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          close();
          throw const FormatException('日历请求超时，请重新连接');
        },
      );
      final items = page[_google ? 'items' : 'value'];
      if (items is! List ||
          items.any((i) => i is! Map) ||
          rows.length + items.length > 2000) {
        throw _incomplete;
      }
      rows.addAll(items.cast<Map>());
      final next = page[_google ? 'nextPageToken' : '@odata.nextLink'];
      if (next == null) return rows;
      if (next is! String || next.isEmpty) throw _incomplete;
      if (_google) {
        url = first.replace(
          queryParameters: {...first.queryParameters, 'pageToken': next},
        );
      } else {
        final link = Uri.tryParse(next);
        if (link == null ||
            link.scheme != 'https' ||
            link.host != first.host ||
            link.port != 443 ||
            link.userInfo.isNotEmpty ||
            link.hasFragment ||
            link.path != first.path ||
            !link.hasQuery) {
          throw _incomplete;
        }
        url = link;
      }
    }
  }

  Future<List<CalendarSource>> calendars() async {
    final rows = await _pages(
      _google
          ? _endpoint(
              ['users', 'me', 'calendarList'],
              {
                'minAccessRole': 'reader',
                'fields': 'nextPageToken,items(id,summary,summaryOverride)',
              },
            )
          : _endpoint(['calendars'], {r'$select': 'id,name,owner'}),
    );
    final ids = <String>{};
    return rows.map((row) {
      final id = row['id'];
      if (id is! String ||
          id.trim().isEmpty ||
          id == '.' ||
          id == '..' ||
          !ids.add(id)) {
        throw _incomplete;
      }
      final name = _google
          ? row['summaryOverride'] ?? row['summary']
          : row['name'];
      final account = _google ? id : row['owner']?['address'];
      return CalendarSource(id, name ?? id, account ?? provider.label);
    }).toList();
  }

  DateTime _time(Map point) {
    final value = point['dateTime'];
    if (_google && value == null && point['date'] is String) {
      final date = DateTime.tryParse(point['date']);
      if (date != null &&
          date.toIso8601String().split('T').first == point['date']) {
        return date;
      }
    }
    if (value is! String ||
        !RegExp(
          r'^\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d{1,9})?)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)?$',
        ).hasMatch(value)) {
      throw _incomplete;
    }
    // DateTime.parse normalizes out-of-range days into the following month.
    final date = value.substring(0, 10);
    if (DateTime.tryParse('${date}T00:00:00Z')
            ?.toIso8601String()
            .substring(0, 10) !=
        date) {
      throw _incomplete;
    }
    final hasOffset = RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(value);
    if (!hasOffset && (_google || point['timeZone'] != 'UTC')) {
      throw _incomplete;
    }
    final parsed = DateTime.tryParse(hasOffset ? value : '${value}Z');
    if (parsed == null) throw _incomplete;
    return parsed.toLocal();
  }

  Future<List<OfficeEvent>> events(
    List<CalendarSource> selected,
    DateTime date,
  ) async {
    if (selected.isEmpty || selected.length > 10) {
      throw const FormatException('请选择 1 至 10 个在线日历');
    }
    final from = day(date), to = day(date, 1);
    final result = <OfficeEvent>[];
    for (final source in selected) {
      final rows = await _pages(
        _endpoint(
          ['calendars', source.id, _google ? 'events' : 'calendarView'],
          {
            (_google ? 'timeMin' : 'startDateTime'): from
                .toUtc()
                .toIso8601String(),
            (_google ? 'timeMax' : 'endDateTime'): to.toUtc().toIso8601String(),
            if (_google) ...{
              'singleEvents': 'true',
              'fields': 'nextPageToken,items(summary,location,status,start,end,transparency,attendees(self,responseStatus))',
            } else ...{
              r'$select': 'subject,location,isCancelled,responseStatus,start,end,isAllDay,showAs',
              r'$top': '100',
            },
          },
        ),
      );
      for (final row in rows) {
        if (_google
            ? row['status'] == 'cancelled' ||
                  (row['attendees'] as List? ?? []).any(
                    (a) =>
                        a['self'] == true && a['responseStatus'] == 'declined',
                  )
            : row['isCancelled'] == true ||
                  row['responseStatus']?['response'] == 'declined') {
          continue;
        }
        if (row['start'] is! Map || row['end'] is! Map) throw _incomplete;
        final start = _time(row['start']), end = _time(row['end']);
        if (end.isBefore(start)) throw _incomplete;
        if (start == end || !start.isBefore(to) || !end.isAfter(from)) continue;
        final title =
            (row[_google ? 'summary' : 'subject'] as String?)?.trim() ?? '';
        final location = _google
            ? row['location']
            : row['location']?['displayName'];
        result.add(
          OfficeEvent(
            source,
            title.isEmpty ? '无标题会议' : title,
            location ?? '',
            start,
            end,
            busy: _google
                ? row['transparency'] != 'transparent'
                : row['showAs'] != 'free',
            all: _google
                ? row['start']['date'] != null
                : row['isAllDay'] == true,
          ),
        );
        if (result.length > 2000) throw _incomplete;
      }
    }
    return result..sort((a, b) => a.start.compareTo(b.start));
  }
}
