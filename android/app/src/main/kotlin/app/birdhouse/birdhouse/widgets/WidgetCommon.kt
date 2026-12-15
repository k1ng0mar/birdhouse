package app.birdhouse.birdhouse.widgets

import HomeWidgetGlanceState
import HomeWidgetGlanceStateDefinition
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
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
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import app.birdhouse.birdhouse.MainActivity
import es.antonborri.home_widget.actionStartActivity
import java.io.File
import java.util.Calendar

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
}

/**
 * Snapshot of the home_widget shared prefs, written by lib/widget_bridge.dart.
 * Keep the keys in sync with that file. Nothing secret ever lands here
 * (security audit 2026-12-15, M3): no tokens, no location.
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
    val hideText: Boolean,
) {
    /** Inclusive count: the day you got together is day 1. */
    val daysTogether: Int
        get() {
            if (togetherSinceMs <= 0L) return 0
            val start = startOfDay(togetherSinceMs)
            val today = startOfDay(System.currentTimeMillis())
            val diffDays = (today - start) / MILLIS_PER_DAY
            return (diffDays + 1).toInt().coerceAtLeast(1)
        }

    companion object {
        private const val MILLIS_PER_DAY = 86_400_000L

        private fun startOfDay(ms: Long): Long {
            val cal = Calendar.getInstance()
            cal.timeInMillis = ms
            cal.set(Calendar.HOUR_OF_DAY, 0)
            cal.set(Calendar.MINUTE, 0)
            cal.set(Calendar.SECOND, 0)
            cal.set(Calendar.MILLISECOND, 0)
            return cal.timeInMillis
        }

        fun from(prefs: SharedPreferences): WidgetData {
            // Read through the raw map and coerce Numbers, so an Int/Long
            // width change on the Dart side can never crash a widget render
            // with a ClassCastException.
            val all = prefs.all
            fun string(key: String): String = all[key] as? String ?: ""
            fun bool(key: String): Boolean = all[key] as? Boolean ?: false
            fun long(key: String): Long = (all[key] as? Number)?.toLong() ?: 0L
            fun int(key: String): Int = (all[key] as? Number)?.toInt() ?: 0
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
                hideText = bool("bh_hide_text"),
            )
        }
    }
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

/** Decode a doodle PNG from app-private storage, capped for RemoteViews. */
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
abstract class BirdhouseWidget(private val kind: String) : GlanceAppWidget() {
    override val stateDefinition = HomeWidgetGlanceStateDefinition()

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        provideContent {
            val data = WidgetData.from(currentState<HomeWidgetGlanceState>().preferences)
            Content(context, data)
        }
    }

    @Composable
    protected abstract fun Content(context: Context, data: WidgetData)

    internal fun openApp(context: Context, target: String = kind) =
        actionStartActivity<MainActivity>(context, Uri.parse("birdhouse://widget/$target"))
}

/** Rounded card shell shared by all widgets. */
@Composable
internal fun WidgetShell(
    background: Color,
    onClick: () -> androidx.glance.action.Action,
    content: @Composable ColumnScope.() -> Unit,
) {
    Box(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(background)
            .cornerRadius(26.dp)
            .clickable(onClick())
            .padding(16.dp),
    ) {
        Column(modifier = GlanceModifier.fillMaxSize(), content = content)
    }
}

/** Small uppercase label at the top of a widget, e.g. "NOTE FROM LEO". */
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

