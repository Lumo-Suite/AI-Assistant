package com.lumosuite.ai_assistant

import android.Manifest
import android.accounts.Account
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Instances
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.IntentSenderRequest
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset

class OfficeCalendar(private val activity: MainActivity) : MethodChannel.MethodCallHandler {
    private val calendarScopes = listOf("calendar.calendarlist.readonly", "calendar.events.readonly")
        .map { "https://www.googleapis.com/auth/$it" }
    private var scopes = calendarScopes
    private var login: MethodChannel.Result? = null
    private val google = activity.registerForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { response ->
        val grant = runCatching {
            Identity.getAuthorizationClient(activity).getAuthorizationResultFromIntent(response.data)
        }.getOrNull()
        finishLogin(grant)
    }

    private fun finishLogin(grant: AuthorizationResult?) {
        val callback = login ?: return
        login = null
        if (grant == null || grant.accessToken.isNullOrBlank() || !grant.grantedScopes.containsAll(scopes)) {
            callback.error("authorization", "未获得 Google 授权", null)
        } else {
            callback.success(grant.accessToken)
        }
    }

    private fun authorizeGoogle(result: MethodChannel.Result, requested: List<String>, address: String? = null) {
        if (login != null) return result.error("busy", "正在申请授权", null)
        scopes = requested
        login = result
        try {
            val builder = AuthorizationRequest.builder().setRequestedScopes(scopes.map { Scope(it) })
            if (address != null) builder.setAccount(Account(address, "com.google"))
            val request = builder.build()
            Identity.getAuthorizationClient(activity).authorize(request)
                .addOnSuccessListener { grant ->
                    val intent = grant.pendingIntent
                    if (grant.hasResolution() && intent != null) {
                        try {
                            google.launch(IntentSenderRequest.Builder(intent).build())
                        } catch (_: Exception) {
                            finishLogin(null)
                        }
                    } else finishLogin(grant)
                }
                .addOnFailureListener { finishLogin(null) }
        } catch (_: Exception) {
            finishLogin(null)
        }
    }

    private var pending: MethodChannel.Result? = null
    private val permission = activity.registerForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        pending?.success(allowed)
        pending = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val allowed = activity.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED
        when (call.method) {
            "googleCalendar" -> authorizeGoogle(result, calendarScopes)
            "gmailRead" -> authorizeGoogle(result, listOf("https://www.googleapis.com/auth/gmail.readonly"))
            "gmailSync" -> authorizeGoogle(result, listOf("https://mail.google.com/"), call.arguments as String)
            "access" -> {
                if (allowed || call.arguments != true) return result.success(allowed)
                if (pending != null) return result.error("busy", "正在申请授权", null)
                pending = result
                permission.launch(Manifest.permission.READ_CALENDAR)
            }
            "share" -> {
                val text = call.argument<String>("text").orEmpty()
                val app = call.argument<String>("app")
                if (text.isBlank() || text.length > 50000) return result.error("text", "分享内容无效", null)
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, text)
                    when (app) {
                        "feishu" -> setPackage("com.ss.android.lark")
                        "ding" -> setPackage("com.alibaba.android.rimet")
                        "wecom" -> setPackage("com.tencent.wework")
                    }
                }
                try {
                    activity.startActivity(if (send.`package` == null) Intent.createChooser(send, null) else send)
                    result.success(null)
                } catch (_: Exception) {
                    result.error("share", "目标应用不可用，请检查安装或使用系统分享", null)
                }
            }
            "sources", "events" -> {
                if (!allowed) return result.error("denied", "日历读取未授权", null)
                Thread {
                    try {
                        val rows = if (call.method == "sources") sources() else events(call)
                        activity.runOnUiThread { result.success(rows) }
                    } catch (_: Exception) {
                        activity.runOnUiThread { result.error("calendar", "无法读取日历，请检查权限及账户", null) }
                    }
                }.start()
            }
            else -> result.notImplemented()
        }
    }

    private fun sources(): List<Map<String, String>> {
        val rows = mutableListOf<Map<String, String>>()
        val columns = arrayOf(Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME, Calendars.ACCOUNT_NAME)
        requireNotNull(activity.contentResolver.query(Calendars.CONTENT_URI, columns,
            "${Calendars.CALENDAR_ACCESS_LEVEL} >= ?", arrayOf(Calendars.CAL_ACCESS_READ.toString()), null)).use { cursor ->
            while (cursor.moveToNext()) {
                rows.add(mapOf("id" to cursor.getLong(0).toString(), "name" to cursor.getString(1).orEmpty(),
                    "account" to cursor.getString(2).orEmpty()))
            }
        }
        return rows
    }

    private fun events(call: MethodCall): List<Map<String, Any>> {
        val from = requireNotNull(call.argument<Number>("from")).toLong()
        val to = requireNotNull(call.argument<Number>("to")).toLong()
        val ids = requireNotNull(call.argument<List<String>>("ids"))
        require(to - from in 1..90000000L && ids.size in 1..100)
        val builder = Instances.CONTENT_URI.buildUpon()
        // Android stores all-day events at UTC midnight, even for local calendars.
        ContentUris.appendId(builder, from - 86400000L)
        ContentUris.appendId(builder, to + 86400000L)
        val columns = arrayOf(Instances.CALENDAR_ID, Instances.TITLE, Instances.BEGIN, Instances.END,
            Instances.ALL_DAY, Instances.EVENT_LOCATION, Instances.AVAILABILITY, Instances.STATUS, Instances.SELF_ATTENDEE_STATUS)
        val rows = mutableListOf<Map<String, Any>>()
        val filter = "${Instances.CALENDAR_ID} IN (${ids.joinToString(",") { "?" }})"
        requireNotNull(activity.contentResolver.query(builder.build(), columns, filter, ids.toTypedArray(), null)).use { c ->
            while (c.moveToNext()) {
                if (c.getInt(7) == Instances.STATUS_CANCELED || c.getInt(8) == Attendees.ATTENDEE_STATUS_DECLINED) continue
                val all = c.getInt(4) == 1
                fun time(value: Long) = if (!all) value else Instant.ofEpochMilli(value).atZone(ZoneOffset.UTC)
                    .toLocalDate().atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
                val start = time(c.getLong(2))
                val end = time(c.getLong(3))
                if (start >= to || end <= from || end <= start) continue
                rows.add(mapOf("source" to c.getLong(0).toString(), "title" to c.getString(1).orEmpty(),
                    "start" to start, "end" to end, "all" to all, "location" to c.getString(5).orEmpty(),
                    "busy" to (c.getInt(6) != Instances.AVAILABILITY_FREE)))
            }
        }
        return rows
    }
}
