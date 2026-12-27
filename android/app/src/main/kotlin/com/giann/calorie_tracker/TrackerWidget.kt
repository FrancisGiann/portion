package com.giann.calorie_tracker

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.database.sqlite.SQLiteDatabase
import android.os.Bundle
import android.os.Build
import android.util.SizeF
import android.text.SpannableString
import android.text.style.RelativeSizeSpan
import android.text.style.ForegroundColorSpan
import android.text.style.StyleSpan
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import org.json.JSONArray
import java.text.NumberFormat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import kotlin.math.roundToInt

private const val SETTINGS = "TrackerWidgetSettings"
private const val SUMMARY = "HomeWidgetPreferences"
private const val MIDNIGHT = "com.giann.calorie_tracker.MIDNIGHT"

internal data class WidgetStyle(val bg: Int, val text: Int, val dim: Int, val accent: Int, val line: Int, val drawable: Int)
private fun style(bg: String, text: String, dim: String, accent: String, line: String, drawable: Int) =
    WidgetStyle(Color.parseColor("#$bg"), Color.parseColor("#$text"), Color.parseColor("#$dim"),
        Color.parseColor("#$accent"), Color.parseColor("#$line"), drawable)

private fun palette(name: String, amoled: Boolean): WidgetStyle {
    val base = when (name) {
        "Tide" -> style("11161e", "eef4ff", "adbbce", "8ebdff", "323f50", R.drawable.widget_tide)
        "Tempo" -> style("171917", "fafaf9", "bbc1b6", "e0ec98", "3d423c", R.drawable.widget_tempo)
        "Baby Blue" -> style("e3f2ff", "142e49", "435f78", "579fdd", "bcd8f1", R.drawable.widget_baby_blue)
        "Sage" -> style("e9f6e9", "173a2c", "486658", "46966f", "c4dfcd", R.drawable.widget_sage)
        "Blush" -> style("fff0f3", "472133", "775265", "cf6d90", "f1ced9", R.drawable.widget_blush)
        "Pure-Black AMOLED" -> style("000000", "f4f4f3", "a6aab0", "87e3b8", "303034", R.drawable.widget_amoled)
        "Retro-Tech Gauge" -> style("171b13", "edf4cd", "a8b48c", "d6e991", "39452b", R.drawable.widget_gauge)
        "Modern Dark" -> style("121316", "f4f4f3", "a6aab0", "87e3b8", "303238", R.drawable.widget_modern_dark)
        else -> style("121316", "f4f4f3", "a6aab0", "87e3b8", "303238", R.drawable.widget_midnight)
    }
    return if (amoled) base.copy(bg = Color.BLACK, text = Color.parseColor("#f4f4f3"),
        dim = Color.parseColor("#a6aab0"), line = Color.parseColor("#303034"), drawable = R.drawable.widget_amoled) else base
}

class TrackerWidget : AppWidgetProvider() {
    companion object {
        private val lock = Any()
        fun ids(context: Context): IntArray = AppWidgetManager.getInstance(context)
            .getAppWidgetIds(ComponentName(context, TrackerWidget::class.java))
        fun revision(context: Context): Long = summary(context)?.optLong("revision", 0L) ?: 0L
        fun publish(context: Context, data: String): Boolean = synchronized(lock) {
            val parsed = JSONObject(data)
            if (parsed.optInt("version") != 1 || parsed.optLong("revision") <= revision(context)) return@synchronized false
            context.getSharedPreferences(SUMMARY, Context.MODE_PRIVATE).edit().putString("summary", data).commit()
        }
        private fun summary(context: Context): JSONObject? = try {
            context.getSharedPreferences(SUMMARY, Context.MODE_PRIVATE).getString("summary", null)?.let { JSONObject(it) }
        } catch (_: Exception) { null }
        // A manual clock change can move outside the published seven-day
        // window. Read the local database without changing it in that case.
        private fun readDay(context: Context, date: String): JSONObject? {
            val file = context.getDatabasePath("tracker.db")
            if (!file.exists()) return null
            return try {
                SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
                    var goal = 2000
                    db.rawQuery("SELECT kcal FROM goals WHERE date <= ? ORDER BY date DESC LIMIT 1", arrayOf(date)).use {
                        if (it.moveToFirst()) goal = it.getInt(0)
                    }
                    var kcal = 0.0
                    val sums = DoubleArray(3)
                    val known = BooleanArray(3)
                    val partial = BooleanArray(3)
                    val keys = arrayOf("protein", "carbs", "fat")
                    val recent = JSONArray()
                    db.rawQuery("SELECT name, portion, nutrition FROM logs WHERE date = ? AND deleted = 0 ORDER BY timestamp DESC, id DESC", arrayOf(date)).use { rows ->
                        while (rows.moveToNext()) {
                            val n = JSONObject(rows.getString(2))
                            val energy = n.optDouble("kcal", 0.0)
                            kcal += energy
                            for (i in keys.indices) {
                                val value = n.optDouble(keys[i], Double.NaN)
                                if (value.isFinite()) { known[i] = true; sums[i] += value } else partial[i] = true
                            }
                            if (recent.length() < 4) recent.put(JSONObject()
                                .put("name", rows.getString(0)).put("portion", rows.getString(1)).put("kcal", energy))
                        }
                    }
                    JSONObject().put("kcal", kcal).put("goal", goal).put("recent", recent).apply {
                        for (i in keys.indices) {
                            put(keys[i], if (known[i] || !partial[i]) sums[i] else JSONObject.NULL)
                            put("partial" + keys[i].replaceFirstChar { it.uppercase() }, partial[i])
                        }
                    }
                }
            } catch (_: Exception) { null }
        }
        fun settings(context: Context, id: Int): Map<String, Any> {
            val prefs = context.getSharedPreferences(SETTINGS, Context.MODE_PRIVATE)
            val key = if (prefs.contains("follow_$id")) id else 0
            return mapOf("id" to id, "follow" to prefs.getBoolean("follow_$key", true),
                "layout" to (prefs.getString("layout_$key", "Minimal") ?: "Minimal"),
                "style" to (prefs.getString("style_$key", "Midnight") ?: "Midnight"))
        }
        fun configure(context: Context, id: Int, follow: Boolean, layout: String, style: String) {
            if (id != 0 && !ids(context).contains(id)) return
            val validLayouts = setOf("Minimal", "Nutrition", "Progress & Streak")
            val validStyles = setOf("Midnight", "Tide", "Tempo", "Baby Blue", "Sage", "Blush",
                "Modern Dark", "Pure-Black AMOLED", "Retro-Tech Gauge")
            if (layout !in validLayouts || style !in validStyles) return
            context.getSharedPreferences(SETTINGS, Context.MODE_PRIVATE).edit()
                .putBoolean("follow_$id", follow).putString("layout_$id", layout).putString("style_$id", style).commit()
            if (id != 0) render(context, AppWidgetManager.getInstance(context), id)
        }
        private fun date(calendar: Calendar): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(calendar.time)
        private fun alarm(context: Context): PendingIntent = PendingIntent.getBroadcast(context, 0,
            Intent(context, TrackerWidget::class.java).setAction(MIDNIGHT),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        private fun schedule(context: Context) {
            val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = alarm(context)
            if (ids(context).isEmpty()) { manager.cancel(intent); return }
            val next = Calendar.getInstance().apply {
                add(Calendar.DAY_OF_YEAR, 1)
                set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            }
            try { manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.timeInMillis, intent) }
            catch (_: RuntimeException) { /* The next update will retry scheduling. */ }
        }
        private fun format(n: Int): String = NumberFormat.getIntegerInstance(Locale.US).format(n)
        private fun remainingText(n: Int, over: Boolean, dim: Int, labelScale: Float = .44f): CharSequence {
            val amount = format(kotlin.math.abs(n))
            val text = SpannableString("$amount kcal ${if (over) "over" else "left"}")
            text.setSpan(RelativeSizeSpan(labelScale), amount.length, text.length, 0)
            text.setSpan(StyleSpan(android.graphics.Typeface.NORMAL), amount.length, text.length, 0)
            text.setSpan(ForegroundColorSpan(dim), amount.length, text.length, 0)
            return text
        }
        private fun blend(from: Int, to: Int, amount: Float): Int {
            val a = amount.coerceIn(0f, 1f)
            fun channel(x: Int, y: Int) = (x + (y - x) * a).roundToInt()
            return Color.rgb(channel(Color.red(from), Color.red(to)),
                channel(Color.green(from), Color.green(to)), channel(Color.blue(from), Color.blue(to)))
        }
        private fun bar(progress: Float, style: WidgetStyle, active: Int): Bitmap {
            val bitmap = Bitmap.createBitmap(360, 10, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.color = style.line
            canvas.drawRoundRect(RectF(0f, 0f, 360f, 10f), 5f, 5f, paint)
            if (progress > 0f) {
                paint.color = active
                canvas.drawRoundRect(RectF(0f, 0f, 360f * progress, 10f), 5f, 5f, paint)
            }
            return bitmap
        }
        private fun flame(color: Int): Bitmap {
            val bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            canvas.scale(2f, 2f)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                this.color = color
                style = Paint.Style.STROKE
                strokeWidth = 1.7f
                strokeJoin = Paint.Join.ROUND
                strokeCap = Paint.Cap.ROUND
            }
            val outline = Path().apply {
                moveTo(12f, 22f)
                cubicTo(8f, 22f, 5f, 19f, 5f, 15f)
                cubicTo(5f, 12f, 7f, 10f, 8.5f, 8.5f)
                cubicTo(9f, 10f, 9.8f, 11f, 10.8f, 11.7f)
                cubicTo(11.3f, 8f, 12.8f, 4.6f, 15.5f, 2f)
                cubicTo(16.3f, 6f, 18.2f, 8.4f, 20f, 10.7f)
                cubicTo(21.2f, 12.3f, 22f, 13.7f, 22f, 15.5f)
                cubicTo(22f, 19.1f, 19f, 22f, 15f, 22f)
                close()
            }
            canvas.drawPath(outline, paint)
            return bitmap
        }
        private fun ring(progress: Float, remaining: Int, over: Boolean, style: WidgetStyle, active: Int): Bitmap {
            val bitmap = Bitmap.createBitmap(256, 256, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = style.line; this.style = Paint.Style.STROKE; strokeWidth = 10f; strokeCap = Paint.Cap.ROUND
            }
            val bounds = RectF(12f, 12f, 244f, 244f)
            canvas.drawArc(bounds, -90f, 360f, false, paint)
            paint.color = active
            canvas.drawArc(bounds, -90f, 360f * progress, false, paint)
            paint.style = Paint.Style.FILL
            paint.textAlign = Paint.Align.CENTER
            paint.typeface = android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL)
            paint.color = if (over) active else style.text
            paint.textSize = if (remaining >= 10000) 37f else 48f
            canvas.drawText(format(remaining), 128f, 132f, paint)
            paint.color = style.dim; paint.textSize = 24f
            canvas.drawText(if (over) "kcal over" else "kcal left", 128f, 164f, paint)
            return bitmap
        }
        private fun render(context: Context, manager: AppWidgetManager, id: Int) {
            val data = summary(context) ?: JSONObject()
            val config = settings(context, id)
            val follow = config["follow"] as Boolean
            val styleName = if (follow) data.optString("theme", "Midnight") else config["style"] as String
            val style = palette(styleName,
                follow && data.optBoolean("amoled", false))
            val layout = config["layout"] as String
            val now = Calendar.getInstance()
            val today = date(now)
            val day = data.optJSONObject("days")?.optJSONObject(today) ?: readDay(context, today)
            val goal = (day?.optInt("goal", data.optInt("goal", 2000)) ?: data.optInt("goal", 2000)).coerceAtLeast(1)
            val kcal = (day?.optDouble("kcal", 0.0) ?: 0.0).roundToInt().coerceAtLeast(0)
            val remaining = goal - kcal
            val over = remaining < 0
            val progress = (kcal.toFloat() / goal).coerceIn(0f, 1f)
            val active = if (over) Color.parseColor("#ef5350")
                else if (styleName in setOf("Midnight", "Modern Dark", "Pure-Black AMOLED"))
                    blend(style.accent, Color.parseColor("#ffb74d"), (progress - .8f) / .2f)
                else style.accent
            val datesArray = data.optJSONArray("trackedDates")
            val dates = mutableSetOf<String>()
            if (datesArray != null) for (i in 0 until datesArray.length()) dates.add(datesArray.optString(i))
            var streak = 0
            val cursor = now.clone() as Calendar
            if (date(cursor) !in dates) cursor.add(Calendar.DAY_OF_YEAR, -1)
            while (date(cursor) in dates && streak < 100000) {
                streak++; cursor.add(Calendar.DAY_OF_YEAR, -1)
            }
            val options = manager.getAppWidgetOptions(id)
            val trackBitmap = bar(progress, style, active)
            val ringBitmap = ring(progress, kotlin.math.abs(remaining), over, style, active)
            val flameBitmap = flame(active)
            fun makeViews(width: Int, height: Int): RemoteViews {
            val compact = width < 210
            val ringCompact = compact && height >= 110
            val shortWide = !compact && height < 95
            val historyCapacity = if (compact) 0 else when {
                height >= 270 -> 4
                height >= 250 -> 3
                height >= 230 -> 2
                height >= 210 -> 1
                else -> 0
            }
            val views = RemoteViews(context.packageName, R.layout.tracker_widget)
            views.setInt(R.id.widget_root, "setBackgroundResource", style.drawable)
            val density = context.resources.displayMetrics.density
            fun dp(value: Int) = (value * density).roundToInt()
            val inset = if (compact) 12 else if (width < 280) 14 else 20
            val shortCompact = (compact && !ringCompact && height <= 75) || shortWide
            val verticalInset = when {
                shortCompact -> 5
                !compact && height < 110 -> 6
                else -> 14
            }
            views.setViewPadding(R.id.widget_root, dp(inset), dp(verticalInset), dp(inset), dp(verticalInset))
            views.setTextViewTextSize(R.id.compact_left, android.util.TypedValue.COMPLEX_UNIT_SP,
                if (shortWide) 24f else if (shortCompact) 19f else 23f)
            val headlineSize = when {
                height < 110 -> 24f
                width < 250 -> 30f
                height < 145 || width < 300 -> 36f
                else -> 44f
            }
            val extraDigits = (format(kotlin.math.abs(remaining)).length - 5).coerceAtLeast(0)
            views.setTextViewTextSize(R.id.full_left, android.util.TypedValue.COMPLEX_UNIT_SP,
                (headlineSize - extraDigits * 3f).coerceAtLeast(16f))
            views.setViewVisibility(R.id.full_streak_group, if (layout == "Progress & Streak") View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.compact_bar, if ((compact && !ringCompact) || shortWide) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.compact_ring, if (ringCompact) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.full_bar, if (!compact && !shortWide && layout != "Nutrition") View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.nutrition, if (!compact && !shortWide && layout == "Nutrition") View.VISIBLE else View.GONE)
            val fullNutrition = height >= 145
            for (view in intArrayOf(R.id.nutrition_today, R.id.nutrition_footer))
                views.setViewVisibility(view, if (fullNutrition) View.VISIBLE else View.GONE)
            val recent = day?.optJSONArray("recent")
            views.setViewVisibility(R.id.history,
                if (historyCapacity > 0 && (recent?.length() ?: 0) > 0) View.VISIBLE else View.GONE)
            val left = remainingText(remaining, over, style.dim)
            views.setTextViewText(R.id.compact_left, left)
            views.setTextColor(R.id.compact_left, if (over) active else style.text)
            views.setImageViewBitmap(R.id.compact_track, trackBitmap)
            views.setImageViewBitmap(R.id.full_track, trackBitmap)
            views.setImageViewBitmap(R.id.compact_ring, ringBitmap)
            views.setImageViewBitmap(R.id.nutrition_ring, ringBitmap)
            views.setTextViewText(R.id.full_left, remainingText(remaining, over, style.dim, .35f))
            views.setTextColor(R.id.full_left, if (over) active else style.text)
            views.setTextColor(R.id.full_today, style.text)
            views.setImageViewBitmap(R.id.full_flame, flameBitmap)
            views.setTextViewText(R.id.full_streak, "$streak")
            views.setContentDescription(R.id.full_streak_group, "$streak day streak")
            views.setTextColor(R.id.full_streak, active)
            views.setImageViewBitmap(R.id.nutrition_track, trackBitmap)
            views.setTextColor(R.id.nutrition_today, style.text)
            for (view in intArrayOf(R.id.full_eaten, R.id.nutrition_eaten)) {
                views.setTextViewText(view, "${format(kcal)} eaten")
                views.setTextColor(view, style.dim)
            }
            for (view in intArrayOf(R.id.full_goal, R.id.nutrition_goal)) {
                views.setTextViewText(view, "${format(goal)} goal")
                views.setTextColor(view, style.dim)
            }
            for ((view, label, key) in listOf(Triple(R.id.protein, "Protein", "protein"),
                Triple(R.id.carbs, "Carbs", "carbs"), Triple(R.id.fat, "Fat", "fat"))) {
                val value = day?.optDouble(key, Double.NaN) ?: Double.NaN
                val display = if (value.isFinite()) "${value.roundToInt()} g" else "—"
                val partial = day?.optBoolean("partial$label", false) == true && value.isFinite()
                views.setTextViewText(view, "$label   $display${if (partial) "*" else ""}")
                views.setTextColor(view, style.text)
            }
            for ((index, view) in intArrayOf(R.id.recent_1, R.id.recent_2, R.id.recent_3, R.id.recent_4).withIndex()) {
                val item = recent?.optJSONObject(index)
                views.setViewVisibility(view, if (item != null && index < historyCapacity) View.VISIBLE else View.GONE)
                if (item != null) {
                    views.setTextViewText(view, "${item.optString("name")} · ${format(item.optDouble("kcal").roundToInt())} kcal")
                    views.setTextColor(view, style.dim)
                }
            }
            val launch = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_VIEW)
                .setData(android.net.Uri.parse("calorietracker://search"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            views.setOnClickPendingIntent(R.id.widget_root, PendingIntent.getActivity(context, id, launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            return views
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                    ?.filter { it.width > 0 && it.height > 0 }?.take(16)
                if (!sizes.isNullOrEmpty()) {
                    manager.updateAppWidget(id, RemoteViews(sizes.associateWith {
                        makeViews(it.width.roundToInt(), it.height.roundToInt())
                    }))
                    return
                }
            }
            val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250).takeIf { it > 0 } ?: 250
            val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110).takeIf { it > 0 } ?: 110
            manager.updateAppWidget(id, makeViews(width, height))
        }
    }
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { id ->
            val prefs = context.getSharedPreferences(SETTINGS, Context.MODE_PRIVATE)
            if (!prefs.contains("follow_$id")) {
                val config = settings(context, 0)
                configure(context, id, config["follow"] as Boolean, config["layout"] as String, config["style"] as String)
            } else render(context, manager, id)
        }
        schedule(context)
    }
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        render(context, manager, id)
    }
    override fun onDeleted(context: Context, ids: IntArray) {
        val edit = context.getSharedPreferences(SETTINGS, Context.MODE_PRIVATE).edit()
        ids.forEach { edit.remove("follow_$it").remove("layout_$it").remove("style_$it") }
        edit.apply()
    }
    override fun onDisabled(context: Context) { schedule(context) }
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action in setOf(MIDNIGHT, Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED)) {
            val manager = AppWidgetManager.getInstance(context)
            ids(context).forEach { render(context, manager, it) }
            schedule(context)
        }
    }
}
