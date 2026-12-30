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
import java.util.Locale

// The nine single-purpose widgets. The combined one is MegaWidget.kt; shared
// layout, data and styling are in WidgetCommon.kt.

// The five small (2x2) widgets. One question each,
// answered at a glance; colour says who it came from. Every colour goes
// through data.fg(...) so a Widget Studio background stays readable.

class DaysTogetherWidget : BirdhouseWidget("days-together") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val days = data.daysTogether
        val goal = dayGoal(days)
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoBitmap) {
            WidgetLabel("${data.selfName} + ${data.partnerName}", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                "$days",
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 46.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 1,
            )
            WidgetSub("days together", data.fg(Nest.mutedOnLight))
            if (goal != null) {
                Spacer(GlanceModifier.height(6.dp))
                ProgressBar(
                    goal.progress,
                    data.fg(Nest.ink).copy(alpha = 0.14f),
                    data.accent(Nest.cobalt),
                )
                Spacer(GlanceModifier.height(3.dp))
                WidgetSub(goal.label, data.fg(Nest.ink))
            }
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
                "Both showed up today."
            data.streakPartnerDone ->
                "${data.partnerName} showed up. Your turn."
            data.streakSelfDone ->
                "Waiting on ${data.partnerName}."
            data.streakDays > 0 ->
                "Show up today to keep it going."
            else ->
                "Start today, together."
        }
        val goal = streakGoal(data.streakDays)
        val cardBg = data.background(Nest.citron)
        // The two of you, as two dots next to the number: filled once
        // each has shown up today. Fall back to the card's own ink when
        // the chosen card is the dot's own brand colour.
        val selfDone = when (cardBg) {
            Nest.cobalt, Nest.cobaltDeep -> data.fg(Nest.ink)
            else -> Nest.cobalt
        }
        val partnerDone = when (cardBg) {
            Nest.tangerine, Nest.tangerineDeep -> data.fg(Nest.ink)
            else -> Nest.tangerine
        }
        val pending = data.fg(Nest.ink).copy(alpha = 0.18f)
        WidgetShell(data.background(Nest.citron), { openApp(context) }, data.photoBitmap) {
            WidgetLabel("Us streak", data.fg(Nest.ink))
            Spacer(GlanceModifier.defaultWeight())
            Row(verticalAlignment = Alignment.Vertical.CenterVertically) {
                Text(
                    "${data.streakDays}",
                    style = TextStyle(
                        color = ColorProvider(data.fg(Nest.ink)),
                        fontSize = 46.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                    maxLines = 1,
                )
                Spacer(GlanceModifier.width(8.dp))
                Column {
                    Dot(if (data.streakSelfDone) selfDone else pending, 9.dp)
                    Spacer(GlanceModifier.height(4.dp))
                    Dot(if (data.streakPartnerDone) partnerDone else pending, 9.dp)
                }
            }
            Spacer(GlanceModifier.height(6.dp))
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                verticalAlignment = Alignment.Vertical.CenterVertically,
            ) {
                Box(modifier = GlanceModifier.defaultWeight()) {
                    ProgressBar(
                        goal.progress,
                        data.fg(Nest.ink).copy(alpha = 0.16f),
                        data.accent(Nest.tangerine),
                    )
                }
                Spacer(GlanceModifier.width(8.dp))
                Text(
                    goal.label,
                    style = TextStyle(
                        color = ColorProvider(data.fg(Nest.ink)),
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                    maxLines = 1,
                )
            }
            Spacer(GlanceModifier.height(6.dp))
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
        WidgetShell(data.background(Nest.tangerine), { openApp(context) }, data.photoBitmap) {
            Row(verticalAlignment = Alignment.Vertical.CenterVertically) {
                AvatarDot(
                    from,
                    data.fg(Nest.ink),
                    data.pillInk(Nest.tangerine),
                    size = 18.dp,
                )
                Spacer(GlanceModifier.width(6.dp))
                Box(modifier = GlanceModifier.defaultWeight()) {
                    WidgetLabel("Note from $from", data.fg(Nest.ink))
                }
            }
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
        // Only one bitmap per RemoteViews tree: a photo card skips the
        // doodle image rather than sending both and exceeding the limit.
        val bitmap = if (data.photoBacked) null else loadCanvasBitmap(data.canvasImagePath)
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoBitmap) {
            Row(verticalAlignment = Alignment.Vertical.CenterVertically) {
                AvatarDot(from, data.fg(Nest.ink), data.pillInk(Nest.paper), size = 18.dp)
                Spacer(GlanceModifier.width(6.dp))
                Box(modifier = GlanceModifier.defaultWeight()) {
                    WidgetLabel("$from drew", data.fg(Nest.mutedOnLight))
                }
            }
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
                if (!data.photoBacked) {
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
        val state = data.sparkState
        val known = state.isNotBlank() && state != "none"
        val selfDone = state == "waiting" || state == "both"
        val partnerDone = state == "yours" || state == "both"
        val fg = data.fg(Nest.paper)
        WidgetShell(data.background(Nest.cobalt), { openApp(context) }, data.photoBitmap) {
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                verticalAlignment = Alignment.Vertical.CenterVertically,
            ) {
                Box(modifier = GlanceModifier.defaultWeight()) {
                    WidgetLabel("Daily Spark", fg)
                }
                // Two small answer dots: full once each of you has answered.
                if (known) {
                    Dot(if (selfDone) fg else fg.copy(alpha = 0.28f), 7.dp)
                    Spacer(GlanceModifier.width(4.dp))
                    Dot(if (partnerDone) fg else fg.copy(alpha = 0.28f), 7.dp)
                }
            }
            Spacer(GlanceModifier.defaultWeight())
            val body = when {
                data.hideText -> "Today's Spark is waiting."
                data.sparkQuestion.isNotBlank() -> data.sparkQuestion
                else -> "No Spark yet today."
            }
            Text(
                body,
                style = TextStyle(
                    color = ColorProvider(fg),
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 5,
            )
            Spacer(GlanceModifier.height(8.dp))
            // The status is the card's call to action, so it gets pill
            // emphasis instead of trailing small print. The sentence itself
            // is composed Dart-side ("Your turn." / "Both answered.").
            if (data.sparkStatus.isNotBlank()) {
                Box(
                    modifier = GlanceModifier
                        .background(fg)
                        .cornerRadius(999.dp)
                        .padding(horizontal = 12.dp, vertical = 7.dp),
                ) {
                    Text(
                        data.sparkStatus,
                        style = TextStyle(
                            // Invert against the card's effective background,
                            // not ink/paper literals: on a light Widget Studio
                            // card the pill is ink with paper text.
                            color = ColorProvider(data.pillInk(Nest.cobalt)),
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
        val until = daysUntil(data.nextPlanAtMs)
        val soon = until == "today" || until == "tomorrow"
        WidgetShell(data.background(Nest.paper), { openApp(context, "plans-countdown") }, data.photoBitmap) {
            WidgetLabel("Next plan", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                if (data.nextPlanTitle.isBlank()) "No plan yet" else data.nextPlanTitle,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 2,
            )
            Spacer(GlanceModifier.height(6.dp))
            if (data.nextPlanAtMs > 0L) {
                WidgetSub(
                    planLine(data.nextPlanAtMs),
                    if (soon) data.accent(Nest.cobalt) else data.fg(Nest.mutedOnLight),
                )
            } else {
                WidgetSub("Tap to add one", data.fg(Nest.mutedOnLight))
            }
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
        val online = seenRecently(data.partnerSeenAtMs) && !data.hideText && data.distanceKm >= 0
        val sub = when {
            data.distanceKm < 0 -> "Sharing is off"
            data.partnerSeenAtMs <= 0L -> "km apart"
            data.hideText -> "km apart"
            else -> "km apart · ${relativeTime(data.partnerSeenAtMs)}"
        }
        val cardBg = data.background(Nest.paper)
        // Two dots for the two of you, joined by the distance line.
        val selfDot = when (cardBg) {
            Nest.cobalt, Nest.cobaltDeep -> data.fg(Nest.ink)
            else -> Nest.cobalt
        }
        val partnerDot = when (cardBg) {
            Nest.tangerine, Nest.tangerineDeep -> data.fg(Nest.ink)
            else -> Nest.tangerine
        }
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoBitmap) {
            WidgetLabel(data.partnerName, data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                verticalAlignment = Alignment.Vertical.CenterVertically,
            ) {
                Dot(selfDot, 9.dp)
                Spacer(GlanceModifier.width(6.dp))
                Box(
                    modifier = GlanceModifier
                        .defaultWeight()
                        .height(2.dp)
                        .background(data.fg(Nest.ink).copy(alpha = 0.22f))
                        .cornerRadius(999.dp),
                ) { }
                Spacer(GlanceModifier.width(6.dp))
                Dot(partnerDot, 9.dp)
            }
            Spacer(GlanceModifier.height(6.dp))
            Text(
                if (data.distanceKm < 0) "Off"
                else String.format(Locale.US, "%,.0f", data.distanceKm),
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 34.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 1,
            )
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                verticalAlignment = Alignment.Vertical.CenterVertically,
            ) {
                if (online) {
                    Dot(Nest.green, 7.dp)
                    Spacer(GlanceModifier.width(5.dp))
                }
                Box(modifier = GlanceModifier.defaultWeight()) {
                    WidgetSub(sub, data.fg(Nest.mutedOnLight))
                }
            }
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
        val title = if (data.hideText) "A memory is saved." else
            data.memoryTitle.ifBlank { "No memory yet" }
        val whenText = relativeTime(data.memoryAtMs)
        // With a photo the memory itself becomes the card, full-bleed behind
        // a scrim, instead of a postage stamp inside the card.
        if (photo != null) {
            PhotoShell(photo, { openApp(context, "memories") }) {
                WidgetLabel("Latest memory", Nest.paper.copy(alpha = 0.85f))
                Spacer(GlanceModifier.defaultWeight())
                Text(
                    title,
                    style = TextStyle(
                        color = ColorProvider(Nest.paper),
                        fontSize = 22.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                    maxLines = 3,
                )
                Spacer(GlanceModifier.height(4.dp))
                WidgetSub(whenText, Nest.paper.copy(alpha = 0.85f))
            }
            return
        }
        WidgetShell(data.background(Nest.paper), { openApp(context, "memories") }, data.photoBitmap) {
            WidgetLabel("Latest memory", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                title,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 3,
            )
            Spacer(GlanceModifier.height(4.dp))
            WidgetSub(whenText, data.fg(Nest.mutedOnLight))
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
            data.photoBitmap,
            padding = 10.dp,
        ) {
            Box(
                modifier = GlanceModifier.fillMaxSize(),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        "${data.daysTogether}",
                        style = TextStyle(
                            color = ColorProvider(data.fg(Nest.ink)),
                            fontSize = 32.sp,
                            fontWeight = FontWeight.Bold,
                        ),
                        maxLines = 1,
                    )
                    Text(
                        "days",
                        style = TextStyle(
                            color = ColorProvider(data.accent(Nest.cobalt)),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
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
