package app.birdhouse.birdhouse.widgets

import HomeWidgetGlanceWidgetReceiver
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Spacer
import androidx.glance.layout.defaultWeight
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider

// The five small (2x2) widgets from the approved design. One question each,
// answered at a glance; colour says who it came from. Every colour goes
// through data.fg(...) so a Widget Studio background stays readable.

class DaysTogetherWidget : BirdhouseWidget("days-together") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoStyle) {
            WidgetLabel("${data.selfName} + ${data.partnerName}", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                "${data.daysTogether}",
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 56.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 1,
            )
            WidgetSub("days together", data.fg(Nest.mutedOnLight))
        }
    }
}

class DaysTogetherReceiver : HomeWidgetGlanceWidgetReceiver<DaysTogetherWidget>() {
    override val glanceAppWidget = DaysTogetherWidget()
}

class UsStreakWidget : BirdhouseWidget("us-streak") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        // Waiting state names who still has to show up today. No guilt
        // copy: a missed day is a freeze/repair, never a scolding.
        val sub = when {
            data.streakSelfDone && data.streakPartnerDone ->
                "Both showed up today. Keep it alive."
            data.streakPartnerDone ->
                "${data.partnerName} showed up. Your turn."
            data.streakSelfDone ->
                "Waiting on ${data.partnerName}."
            data.streakDays > 0 ->
                "Show up today to keep it going."
            else ->
                "Start today, together."
        }
        WidgetShell(data.background(Nest.citron), { openApp(context) }, data.photoStyle) {
            WidgetLabel("Us streak", data.fg(Nest.ink))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                "${data.streakDays}",
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 56.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 1,
            )
            WidgetSub(sub, data.fg(Nest.ink))
        }
    }
}

class UsStreakReceiver : HomeWidgetGlanceWidgetReceiver<UsStreakWidget>() {
    override val glanceAppWidget = UsStreakWidget()
}

class LoveNoteWidget : BirdhouseWidget("love-note") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val from = data.noteFrom.ifBlank { data.partnerName }
        WidgetShell(data.background(Nest.tangerine), { openApp(context) }, data.photoStyle) {
            WidgetLabel("Note from $from", data.fg(Nest.ink))
            Spacer(GlanceModifier.defaultWeight())
            // Hide-text setting (audit M3): anyone holding the phone sees
            // that a note exists, never what it says.
            val body = when {
                data.hideText -> "$from left you a note."
                data.noteText.isNotBlank() -> data.noteText
                else -> "No note yet."
            }
            Text(
                body,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 4,
            )
            Spacer(GlanceModifier.height(4.dp))
            WidgetSub(relativeTime(data.noteAtMs), data.fg(Nest.ink))
        }
    }
}

class LoveNoteReceiver : HomeWidgetGlanceWidgetReceiver<LoveNoteWidget>() {
    override val glanceAppWidget = LoveNoteWidget()
}

class CanvasWidget : BirdhouseWidget("canvas") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val from = data.canvasFrom.ifBlank { data.partnerName }
        val bitmap = loadCanvasBitmap(data.canvasImagePath)
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoStyle) {
            WidgetLabel("$from drew", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.height(8.dp))
            if (bitmap != null) {
                Image(
                    provider = ImageProvider(bitmap),
                    contentDescription = "Doodle from $from",
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .defaultWeight(),
                    contentScale = ContentScale.Fit,
                )
            } else {
                Spacer(GlanceModifier.defaultWeight())
                Text(
                    "Nothing drawn yet.",
                    style = TextStyle(
                        color = ColorProvider(data.fg(Nest.ink)),
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                    maxLines = 2,
                )
            }
            Spacer(GlanceModifier.height(4.dp))
            // The drawing stays; its caption is text, so hide-text hides it.
            if (!data.hideText) {
                WidgetSub(
                    listOf(data.canvasCaption, relativeTime(data.canvasAtMs))
                        .filter { it.isNotBlank() }
                        .joinToString(" · "),
                    data.fg(Nest.mutedOnLight),
                )
            }
        }
    }
}

class CanvasReceiver : HomeWidgetGlanceWidgetReceiver<CanvasWidget>() {
    override val glanceAppWidget = CanvasWidget()
}

class DailySparkWidget : BirdhouseWidget("daily-spark") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        WidgetShell(data.background(Nest.cobalt), { openApp(context) }, data.photoStyle) {
            WidgetLabel("Daily Spark", data.fg(Nest.paper))
            Spacer(GlanceModifier.defaultWeight())
            val body = when {
                data.hideText -> "Today's Spark is waiting."
                data.sparkQuestion.isNotBlank() -> data.sparkQuestion
                else -> "No Spark yet today."
            }
            Text(
                body,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.paper)),
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 5,
            )
            Spacer(GlanceModifier.height(4.dp))
            WidgetSub(data.sparkStatus, data.fg(Nest.paper))
        }
    }
}

class DailySparkReceiver : HomeWidgetGlanceWidgetReceiver<DailySparkWidget>() {
    override val glanceAppWidget = DailySparkWidget()
}
