package com.thatonebird.birdhouse.widgets

import HomeWidgetGlanceWidgetReceiver
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.appwidget.cornerRadius
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider

// The nine single-purpose widgets. The combined one is MegaWidget.kt; shared
// layout, data and styling are in WidgetCommon.kt.

// The five small (2x2) widgets. One question each,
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
            WidgetSub("days in a row", data.fg(Nest.ink))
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
            Spacer(GlanceModifier.height(8.dp))
            // The status is the card's call to action, so it gets pill
            // emphasis instead of trailing small print. The sentence itself
            // is composed Dart-side ("Your turn." / "Both answered. Open it.").
            if (data.sparkStatus.isNotBlank()) {
                Box(
                    modifier = GlanceModifier
                        .background(data.fg(Nest.paper))
                        .cornerRadius(999.dp)
                        .padding(horizontal = 12.dp, vertical = 7.dp),
                ) {
                    Text(
                        data.sparkStatus,
                        style = TextStyle(
                            // Invert against the card's effective background,
                            // not ink/paper literals: on a light Widget Studio
                            // card the pill is ink with paper text.
                            color = ColorProvider(data.background(Nest.cobalt)),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                        ),
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

class DailySparkReceiver : HomeWidgetGlanceWidgetReceiver<DailySparkWidget>() {
    override val glanceAppWidget = DailySparkWidget()
}

// Four more widgets from spec §11: Plans Countdown, Live Distance,
// Memories and a 1x1 Days Compact (Android has no lock-screen widgets).
// All data comes from the snapshot lib/session.dart publishes.

class PlansCountdownWidget : BirdhouseWidget("plans-countdown") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        WidgetShell(data.background(Nest.paper), { openApp(context, "plans-countdown") }, data.photoStyle) {
            WidgetLabel("Next plan", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                if (data.nextPlanTitle.isBlank()) "No plan yet" else data.nextPlanTitle,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 3,
            )
            Spacer(GlanceModifier.height(6.dp))
            WidgetSub(daysUntil(data.nextPlanAtMs), data.fg(Nest.mutedOnLight))
        }
    }
}

class PlansCountdownReceiver : HomeWidgetGlanceWidgetReceiver<PlansCountdownWidget>() {
    override val glanceAppWidget = PlansCountdownWidget()
}

class LiveDistanceWidget : BirdhouseWidget("live-distance") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        // Reading order: who, then how far, then the live bit. The raw
        // number is the hero because "4,602 km" overflows a 2x2 card even
        // at 36sp; the unit lives in the status line instead.
        val sub = when {
            data.distanceKm < 0 -> "Sharing is off"
            data.partnerSeenAtMs <= 0L -> "km away · no last seen yet"
            data.hideText -> "km away · ${data.partnerName} saw it"
            else -> "km away · ${data.partnerName} seen ${relativeTime(data.partnerSeenAtMs)}"
        }
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoStyle) {
            WidgetLabel(data.partnerName, data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                if (data.distanceKm < 0) "Off"
                else String.format(java.util.Locale.US, "%,.0f", data.distanceKm),
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 34.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 1,
            )
            WidgetSub(sub, data.fg(Nest.mutedOnLight))
        }
    }
}

class LiveDistanceReceiver : HomeWidgetGlanceWidgetReceiver<LiveDistanceWidget>() {
    override val glanceAppWidget = LiveDistanceWidget()
}

class MemoriesWidget : BirdhouseWidget("memories") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val photo = loadCanvasBitmap(data.memoryPath)
        WidgetShell(data.background(Nest.paper), { openApp(context, "memories") }, data.photoStyle) {
            WidgetLabel("Latest memory", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.height(8.dp))
            if (photo != null) {
                Image(
                    provider = ImageProvider(photo),
                    contentDescription = "Memory photo",
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .height(96.dp),
                    contentScale = ContentScale.Crop,
                )
            }
            Spacer(GlanceModifier.defaultWeight())
            Text(
                if (data.hideText) "A memory is saved." else
                    data.memoryTitle.ifBlank { "No memory yet" },
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 2,
            )
            Spacer(GlanceModifier.height(4.dp))
            WidgetSub(relativeTime(data.memoryAtMs), data.fg(Nest.mutedOnLight))
        }
    }
}

class MemoriesReceiver : HomeWidgetGlanceWidgetReceiver<MemoriesWidget>() {
    override val glanceAppWidget = MemoriesWidget()
}

class DaysCompactWidget : BirdhouseWidget("days-compact") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        WidgetShell(
            data.background(Nest.paper),
            { openApp(context) },
            data.photoStyle,
            padding = 10.dp,
        ) {
            Box(
                modifier = GlanceModifier.fillMaxSize(),
                contentAlignment = Alignment.Center,
            ) {
                Column {
                    Text(
                        "${data.daysTogether}",
                        style = TextStyle(
                            color = ColorProvider(data.fg(Nest.ink)),
                            fontSize = 34.sp,
                            fontWeight = FontWeight.Bold,
                        ),
                        maxLines = 1,
                    )
                    Text(
                        "days",
                        style = TextStyle(
                            color = ColorProvider(data.fg(Nest.mutedOnLight)),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

class DaysCompactReceiver : HomeWidgetGlanceWidgetReceiver<DaysCompactWidget>() {
    override val glanceAppWidget = DaysCompactWidget()
}
