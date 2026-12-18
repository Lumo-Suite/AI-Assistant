package com.lumosuite.ai_assistant

import android.app.Activity
import android.os.Bundle
import android.widget.ScrollView
import android.widget.TextView

class HealthPrivacyActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        title = "健康数据使用说明"
        val padding = (24 * resources.displayMetrics.density).toInt()
        val explanation = TextView(this).apply {
            setPadding(padding, padding * 2, padding, padding * 2)
            textSize = 17f
            text = "AI Assistant 仅在你主动选择指标时读取最近七天的步数、睡眠、运动或体重，用于在本机展示趋势。\n\n这些数据不写入账本、资料库或云端，不用于广告。退出健康页面后会清除本次显示的数据。你可以在 Health Connect 的应用权限中停止共享。"
        }
        setContentView(ScrollView(this).apply { addView(explanation) })
    }
}
