package com.thatonebird.birdhouse.widgets

import HomeWidgetGlanceState
import HomeWidgetGlanceStateDefinition
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.ImageProvider
import androidx.glance.action.Action
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.currentState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ColumnScope
import androidx.glance.layout.ContentScale
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.thatonebird.birdhouse.MainActivity
import es.antonborri.home_widget.actionStartActivity
import java.io.File
import java.util.Calendar
import java.util.Locale

// Nest tokens (lib/theme.dart). Widgets are fixed-colour brand cards in both
// system themes, per the approved widget design; colour marks who acted.
internal object Nest {
    val ink = Color(0xFF161619) // n900
    val paper = Color(0xFFFFFFFF) // n0
    val mutedOnLight = Color(0xFF6E6E77) // n500
    val pillOnLight = Color(0xFFF6F6F7) // n50
    val cobalt = Color(0xFF2F55F5) // self
    val tangerine = Color(0xFFFF6A2B) // partner
    val citron = Color(0xFFF2DC1D) // streak only
    // Paid Widget Studio looks (style ids 6-9): deep tokens with paper text.
    val n950 = Color(0xFF0C0C0E)
    val cobaltDeep = Color(0xFF1B37B0)
    val tangerineDeep = Color(0xFFA83A08)
    val citronDeep = Color(0xFF6B6000)
}

/**
 * Snapshot of the home_widget shared prefs, written by lib/widget_bridge.dart.
 * Keep the keys in sync with that file. Nothing secret ever lands here
 * (security audit 2026-12-15, M3): no tokens, no raw location; only the
 * distance in km while both partners share a location.
 */
data class WidgetData(
    val paired: Boolean,
    val selfName: String,
    val partnerName: String,
    val togetherSinceMs: Long,
    val streakDays: Int,
    val streakSelfDone: Boolean,
    val streakPartnerDone: Boolean,
    val noteText: String,
    val noteFrom: String,
    val noteAtMs: Long,
    val sparkQuestion: String,
    val sparkStatus: String,
    val canvasImagePath: String,
    val canvasCaption: String,
    val canvasFrom: String,
    val canvasAtMs: Long,
    val nextPlanTitle: String,
    val nextPlanAtMs: Long,
    val distanceKm: Double,
    val partnerSeenAtMs: Long,
    val memoryTitle: String,
    val memoryPath: String,
    val memoryAtMs: Long,
    val bgStyle: Int,
    val photoStyle: String,
    val hideText: Boolean,
) {
    /** Inclusive count: the day you got together is day 1. */
    val daysTogether: Int
        get() {
            if (togetherSinceMs <= 0L) return 0
            val start = startOfDayMs(togetherSinceMs)
            val today = startOfDayMs(System.currentTimeMillis())
            val diffDays = (today - start) / MILLIS_PER_DAY
            return (diffDays + 1).toInt().coerceAtLeast(1)
        }

    /** Null = keep the widget's own card colour (Widget Studio, 0 = default). */
    val customBackground: Color?
        get() = when (bgStyle) {
            1 -> Nest.paper
            2 -> Nest.ink
            3 -> Nest.citron
            4 -> Nest.cobalt
            5 -> Nest.tangerine
            6 -> Nest.n950 // Midnight
            7 -> Nest.cobaltDeep // Tide
            8 -> Nest.tangerineDeep // Ember
            9 -> Nest.citronDeep // Grove
            else -> null
        }

    /** Card colour: the studio choice, or the widget's own when unset. */
    fun background(default: Color): Color = customBackground ?: default

    /** Text colour that stays readable on the chosen card. */
    fun fg(default: Color): Color = when {
        customBackground == null -> default
        bgStyle == 2 || bgStyle == 4 || bgStyle in 6..9 -> Nest.paper
        else -> Nest.ink
    }

    companion object {
        const val MILLIS_PER_DAY = 86_400_000L

        fun from(prefs: SharedPreferences, kind: String): WidgetData {
            // Read through the raw map and coerce Numbers, so an Int/Long
            // width change on the Dart side can never crash a widget render
            // with a ClassCastException.
            val all = prefs.all
            fun string(key: String): String = all[key] as? String ?: ""
            fun bool(key: String): Boolean = all[key] as? Boolean ?: false
            fun long(key: String): Long = (all[key] as? Number)?.toLong() ?: 0L
            fun int(key: String): Int = (all[key] as? Number)?.toInt() ?: 0
            fun double(key: String): Double = (all[key] as? Number)?.toDouble() ?: -1.0
            return WidgetData(
                paired = bool("bh_paired"),
                selfName = string("bh_self_name").ifBlank { "You" },
                partnerName = string("bh_partner_name").ifBlank { "Partner" },
                togetherSinceMs = long("bh_together_since_ms"),
                streakDays = int("bh_streak_days"),
                streakSelfDone = bool("bh_streak_self_done"),
                streakPartnerDone = bool("bh_streak_partner_done"),
                noteText = string("bh_note_text"),
                noteFrom = string("bh_note_from"),
                noteAtMs = long("bh_note_at_ms"),
                sparkQuestion = string("bh_spark_question"),
                sparkStatus = string("bh_spark_status"),
                canvasImagePath = string("bh_canvas_image_path"),
                canvasCaption = string("bh_canvas_caption"),
                canvasFrom = string("bh_canvas_from"),
                canvasAtMs = long("bh_canvas_at_ms"),
                nextPlanTitle = string("bh_next_plan_title"),
                nextPlanAtMs = long("bh_next_plan_at_ms"),
                distanceKm = double("bh_distance_km"),
                partnerSeenAtMs = long("bh_partner_seen_at_ms"),
                memoryTitle = string("bh_memory_title"),
                memoryPath = string("bh_memory_path"),
                memoryAtMs = long("bh_memory_at_ms"),
                bgStyle = int("bh_style_${kind}_bg"),
                photoStyle = string("bh_style_${kind}_photo"),
                hideText = bool("bh_hide_text"),
            )
        }
    }
}

internal fun startOfDayMs(ms: Long): Long {
    val cal = Calendar.getInstance()
    cal.timeInMillis = ms
    cal.set(Calendar.HOUR_OF_DAY, 0)
    cal.set(Calendar.MINUTE, 0)
    cal.set(Calendar.SECOND, 0)
    cal.set(Calendar.MILLISECOND, 0)
    return cal.timeInMillis
}

/** "just now", "22 min ago", "3 h ago", "yesterday", "4 days ago". */
internal fun relativeTime(atMs: Long): String {
    if (atMs <= 0L) return ""
    val elapsedMin = (System.currentTimeMillis() - atMs) / 60_000L
    return when {
        elapsedMin < 1L -> "just now"
        elapsedMin < 60L -> "$elapsedMin min ago"
        elapsedMin < 60L * 24L -> "${elapsedMin / 60L} h ago"
        elapsedMin < 60L * 48L -> "yesterday"
        else -> "${elapsedMin / (60L * 24L)} days ago"
    }
}

/** "in 3 days" / "tomorrow" / "today" / "passed"; blank when no plan. */
internal fun daysUntil(atMs: Long): String {
    if (atMs <= 0L) return ""
    val start = startOfDayMs(atMs)
    val today = startOfDayMs(System.currentTimeMillis())
    val days = ((start - today) / WidgetData.MILLIS_PER_DAY).toInt()
    return when {
        days > 1 -> "in $days days"
        days == 1 -> "tomorrow"
        days == 0 -> "today"
        else -> "just passed"
    }
}

/** "412 km", "1,204 km", "<1 km"; "—" when not sharing. */
internal fun formatDistance(km: Double): String {
    if (km < 0) return "—"
    if (km < 1.0) return "<1 km"
    return String.format(Locale.US, "%,.0f km", km)
}

/** Decode a PNG/JPEG from app-private storage, capped for RemoteViews. */
internal fun loadCanvasBitmap(path: String): Bitmap? {
    if (path.isBlank() || !File(path).isFile) return null
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(path, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sample = 1
    while (bounds.outWidth / (sample * 2) >= 1024 || bounds.outHeight / (sample * 2) >= 1024) {
        sample *= 2
    }
    return BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
}

/**
 * Base for every Birdhouse widget: state comes from home_widget's shared
 * prefs (HomeWidgetGlanceState), taps open the app with a
 * birdhouse://widget/<kind> URI for routing.
 */
abstract class BirdhouseWidget(internal val kind: String) : GlanceAppWidget() {
    override val stateDefinition = HomeWidgetGlanceStateDefinition()

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        provideContent {
            val prefs = currentState<HomeWidgetGlanceState>().preferences
            val data = WidgetData.from(prefs, kind)
            Content(context, data)
        }
    }

    @Composable
    protected abstract fun Content(context: Context, data: WidgetData)

    internal fun openApp(context: Context, target: String = kind) =
        actionStartActivity<MainActivity>(context, Uri.parse("birdhouse://widget/$target"))
}

/** Rounded card shell shared by all widgets: photo background from Widget
 * Studio when set, otherwise the solid brand card colour. */
@Composable
internal fun WidgetShell(
    background: Color,
    onClick: () -> Action,
    photoPath: String = "",
    padding: Dp = 16.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val photo = if (photoPath.isBlank()) null else loadCanvasBitmap(photoPath)
    if (photo != null) {
        Box(
            modifier = GlanceModifier
                .fillMaxSize()
                .cornerRadius(26.dp)
                .clickable(onClick())
                .background(ImageProvider(photo), contentScale = ContentScale.Crop),
        ) {
            Column(
                modifier = GlanceModifier.fillMaxSize().padding(padding),
                content = content,
            )
        }
    } else {
        Box(
            modifier = GlanceModifier
                .fillMaxSize()
                .background(background)
                .cornerRadius(26.dp)
                .clickable(onClick())
                .padding(padding),
        ) {
            Column(modifier = GlanceModifier.fillMaxSize(), content = content)
        }
    }
}

/** Small uppercase label at the top of a widget, e.g. "NOTE FROM ALEX". */
@Composable
internal fun WidgetLabel(text: String, color: Color) {
    Text(
        text.uppercase(),
        style = TextStyle(
            color = ColorProvider(color),
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
        ),
        maxLines = 1,
    )
}

@Composable
internal fun WidgetSub(text: String, color: Color) {
    if (text.isBlank()) return
    Text(
        text,
        style = TextStyle(
            color = ColorProvider(color),
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
        ),
        maxLines = 2,
    )
}

/** Shown before pairing / first publish, instead of fake numbers. */
@Composable
internal fun SetupPlaceholder(context: Context, widget: BirdhouseWidget) {
    WidgetShell(Nest.ink, { widget.openApp(context) }) {
        WidgetLabel("birdhouse.", Nest.paper)
        Box(
            modifier = GlanceModifier.fillMaxSize(),
            contentAlignment = Alignment.BottomStart,
        ) {
            Text(
                "Open Birdhouse to set this up.",
                style = TextStyle(
                    color = ColorProvider(Nest.paper),
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 3,
            )
        }
    }
}
