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
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.thatonebird.birdhouse.MainActivity
import es.antonborri.home_widget.actionStartActivity
import java.io.File
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import kotlin.math.roundToInt

// Nest tokens (lib/theme.dart). Widgets are fixed-colour brand cards in both
// system themes; colour marks who acted.
internal object Nest {
    val ink = Color(0xFF161619) // n900
    val paper = Color(0xFFFFFFFF) // n0
    val mutedOnLight = Color(0xFF6E6E77) // n500
    val cobalt = Color(0xFF2F55F5) // self
    val tangerine = Color(0xFFFF6A2B) // partner
    val citron = Color(0xFFF2DC1D) // streak only
    val green = Color(0xFF14995A) // online / done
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
    val sparkState: String,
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
    /** Decoded once per render and shared by the shell and the fg check. */
    val photoBitmap: Bitmap? by lazy { loadCanvasBitmap(photoStyle) }

    val photoBacked: Boolean
        get() = photoBitmap != null

    /** Inclusive count: the day you got together is day 1. */
    val daysTogether: Int
        get() {
            if (togetherSinceMs <= 0L) return 0
            // Calendar days, not 24 h blocks: DST changes do not shift it.
            val diffDays =
                localDayNumber(System.currentTimeMillis()) - localDayNumber(togetherSinceMs)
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

    /** Text colour that stays readable on the chosen card or photo. */
    fun fg(default: Color): Color = when {
        photoBacked -> Nest.paper
        customBackground == null -> default
        bgStyle == 2 || bgStyle == 4 || bgStyle in 6..9 -> Nest.paper
        else -> Nest.ink
    }

    /** Text colour for a pill filled with [fg] (an inverted chip). */
    fun pillInk(cardDefault: Color): Color =
        if (photoBacked) Nest.ink else background(cardDefault)

    /** A colour that reads on the card: strength bar, accent text. */
    fun accent(default: Color): Color = when {
        photoBacked -> Nest.citron
        customBackground == null -> default
        bgStyle == 2 || bgStyle == 4 || bgStyle in 6..9 -> Nest.citron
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
                sparkState = string("bh_spark_state"),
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

/** One step on a count or streak goal (milestones turn the bar into a win). */
internal data class Goal(val label: String, val progress: Float)

private val DAY_MILESTONES = intArrayOf(7, 30, 50, 100, 200, 365, 500, 730, 1000)
private val STREAK_MILESTONES = intArrayOf(3, 7, 14, 30, 60, 100, 200, 365, 500, 730, 1000)

/** Days together toward the next round-number milestone. */
internal fun dayGoal(days: Int): Goal? {
    if (days <= 0) return null
    if (days in DAY_MILESTONES) return Goal("$days days together!", 1f)
    val next: Int
    val prev: Int
    if (days > DAY_MILESTONES.last()) {
        next = ((days / 365) + 1) * 365
        prev = next - 365
    } else {
        next = DAY_MILESTONES.first { it > days }
        prev = DAY_MILESTONES.lastOrNull { it < next } ?: 0
    }
    val progress = ((days - prev).toFloat() / (next - prev)).coerceIn(0f, 1f)
    return Goal("${next - days} days to $next", progress)
}

/** Current streak toward the next milestone. */
internal fun streakGoal(days: Int): Goal {
    val d = days.coerceAtLeast(0)
    if (d > 0 && d in STREAK_MILESTONES) return Goal("$d in a row!", 1f)
    val next: Int
    val prev: Int
    if (d < STREAK_MILESTONES.last()) {
        next = STREAK_MILESTONES.first { it > d }
        prev = STREAK_MILESTONES.lastOrNull { it < next } ?: 0
    } else {
        next = ((d / 365) + 1) * 365
        prev = next - 365
    }
    val progress = ((d - prev).toFloat() / (next - prev)).coerceIn(0f, 1f)
    return Goal("to $next days", progress)
}

/** Local calendar date as a whole-day number (DST-safe: a day is a date). */
internal fun localDayNumber(ms: Long): Long {
    val local = Calendar.getInstance().apply { timeInMillis = ms }
    val utc = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
        clear()
        set(
            local.get(Calendar.YEAR),
            local.get(Calendar.MONTH),
            local.get(Calendar.DAY_OF_MONTH),
        )
    }
    return utc.timeInMillis / WidgetData.MILLIS_PER_DAY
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
    val days = (localDayNumber(atMs) - localDayNumber(System.currentTimeMillis())).toInt()
    return when {
        days > 1 -> "in $days days"
        days == 1 -> "tomorrow"
        days == 0 -> "today"
        else -> "just passed"
    }
}

/** "Sat 14 Jun · in 3 days"; blank when no plan. */
internal fun planLine(atMs: Long): String {
    if (atMs <= 0L) return ""
    val cal = Calendar.getInstance().apply { timeInMillis = atMs }
    val dow = cal.getDisplayName(Calendar.DAY_OF_WEEK, Calendar.SHORT, Locale.US) ?: ""
    val mon = cal.getDisplayName(Calendar.MONTH, Calendar.SHORT, Locale.US) ?: ""
    val date = "$dow ${cal.get(Calendar.DAY_OF_MONTH)} $mon".trim()
    val until = daysUntil(atMs)
    return if (until.isBlank()) date else "$date · $until"
}

/** True while the partner was seen recently enough to feel present. */
internal fun seenRecently(atMs: Long): Boolean =
    atMs > 0L && System.currentTimeMillis() - atMs < 5 * 60_000L

/** "412 km", "1,204 km", "<1 km"; "—" when not sharing. */
internal fun formatDistance(km: Double): String {
    if (km < 0) return "—"
    if (km < 1.0) return "<1 km"
    return String.format(Locale.US, "%,.0f km", km)
}

/** Longest edge of any widget bitmap; larger images risk RemoteViews Binder limits. */
private const val MAX_WIDGET_BITMAP_PX = 512

/** Decode a PNG/JPEG from app-private storage, capped for RemoteViews. */
internal fun loadCanvasBitmap(path: String): Bitmap? {
    if (path.isBlank() || !File(path).isFile) return null
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(path, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    val maxDim = maxOf(bounds.outWidth, bounds.outHeight)
    var sample = 1
    while (maxDim / sample > MAX_WIDGET_BITMAP_PX) sample *= 2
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

/**
 * Full-bleed photo card with a dark scrim, so overlaid paper text stays
 * readable whatever the photo looks like.
 */
@Composable
internal fun PhotoShell(
    photo: Bitmap,
    onClick: () -> Action,
    padding: Dp = 16.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    Box(
        modifier = GlanceModifier
            .fillMaxSize()
            .cornerRadius(26.dp)
            .clickable(onClick())
            .background(ImageProvider(photo), contentScale = ContentScale.Crop),
    ) {
        Box(
            modifier = GlanceModifier
                .fillMaxSize()
                .cornerRadius(26.dp)
                .background(Color(0x990C0C0E)),
        ) {
            Column(
                modifier = GlanceModifier.fillMaxSize().padding(padding),
                content = content,
            )
        }
    }
}

/** Rounded card shell shared by all widgets: photo background from Widget
 * Studio when set, otherwise the solid brand card colour. */
@Composable
internal fun WidgetShell(
    background: Color,
    onClick: () -> Action,
    photo: Bitmap? = null,
    padding: Dp = 16.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    if (photo != null) {
        PhotoShell(photo, onClick, padding, content)
        return
    }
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

/** Tiny coloured circle: a person dot, a status dot, a progress head. */
@Composable
internal fun Dot(color: Color, size: Dp = 8.dp) {
    Box(
        modifier = GlanceModifier
            .width(size)
            .height(size)
            .background(color)
            .cornerRadius(999.dp),
    ) { }
}

/** Initial in a coloured circle (18dp by default). */
@Composable
internal fun AvatarDot(label: String, background: Color, textColor: Color, size: Dp = 18.dp) {
    val initial = label.trim().firstOrNull()?.uppercaseChar()?.toString() ?: "•"
    Box(
        modifier = GlanceModifier
            .width(size)
            .height(size)
            .background(background)
            .cornerRadius(999.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            initial,
            style = TextStyle(
                color = ColorProvider(textColor),
                fontSize = (size.value * 0.52f).sp,
                fontWeight = FontWeight.Bold,
            ),
            maxLines = 1,
        )
    }
}

/** Rounded status/fact pill. */
@Composable
internal fun Pill(
    label: String,
    background: Color,
    textColor: Color,
    fontSize: Int = 13,
) {
    Box(
        modifier = GlanceModifier
            .background(background)
            .cornerRadius(999.dp)
            .padding(horizontal = 12.dp, vertical = 7.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            style = TextStyle(
                color = ColorProvider(textColor),
                fontSize = fontSize.sp,
                fontWeight = FontWeight.Bold,
            ),
            maxLines = 1,
        )
    }
}

/** Slim bar toward the next milestone. Glance has no fractional width,
 * so the ratio is carried by equal-weight segments instead: Glance takes
 * no arguments on defaultWeight, a plain weight split is all it offers. */
@Composable
internal fun ProgressBar(progress: Float, track: Color, fill: Color, height: Dp = 5.dp) {
    val p = progress.coerceIn(0f, 1f)
    val segments = 24
    val filled = (p * segments).roundToInt()
    Box(
        modifier = GlanceModifier
            .fillMaxWidth()
            .height(height)
            .background(track)
            .cornerRadius(999.dp),
    ) {
        Row(modifier = GlanceModifier.fillMaxSize()) {
            for (i in 0 until segments) {
                if (i < filled) {
                    Box(
                        modifier = GlanceModifier
                            .defaultWeight()
                            .height(height)
                            .background(fill)
                            .cornerRadius(999.dp),
                    ) { }
                } else {
                    Spacer(GlanceModifier.defaultWeight())
                }
                if (i < segments - 1) Spacer(GlanceModifier.width(1.dp))
            }
        }
    }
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
