package com.thatonebird.birdhouse.widgets

import HomeWidgetGlanceWidgetReceiver
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceModifier
import androidx.glance.action.Action
import androidx.glance.action.clickable
import androidx.glance.appwidget.cornerRadius
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider

// Mega (large): days + streak pill, latest note, and the two actions that
// matter. Built in Widget Studio per the design; this is the fixed layout.
class MegaWidget : BirdhouseWidget("mega") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val noteFrom = data.noteFrom.ifBlank { data.partnerName }
        // The primary action follows the day: answer the Spark while it is
        // still yours, write a note once you have both answered.
        val answerSpark = data.sparkState != "waiting" && data.sparkState != "both"
        val primaryLabel = if (answerSpark) "Answer Spark" else "Send a note"
        val primaryTarget = if (answerSpark) "daily-spark" else "love-note"
        val cardBg = data.background(Nest.paper)
        val selfBg = when (cardBg) {
            Nest.cobalt, Nest.cobaltDeep -> data.fg(Nest.ink)
            else -> Nest.cobalt
        }
        val selfFg = if (selfBg == Nest.cobalt) Nest.paper else data.pillInk(Nest.paper)
        val partnerBg = when (cardBg) {
            Nest.tangerine, Nest.tangerineDeep -> data.fg(Nest.ink)
            else -> Nest.tangerine
        }
        val partnerFg = if (partnerBg == Nest.tangerine) Nest.ink else data.pillInk(Nest.paper)
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoBitmap) {
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                verticalAlignment = Alignment.Vertical.Top,
            ) {
                Box(modifier = GlanceModifier.defaultWeight()) {
                    Column {
                        Row(verticalAlignment = Alignment.Vertical.CenterVertically) {
                            AvatarDot(data.selfName, selfBg, selfFg, 18.dp)
                            Spacer(GlanceModifier.width(4.dp))
                            AvatarDot(data.partnerName, partnerBg, partnerFg, 18.dp)
                            Spacer(GlanceModifier.width(6.dp))
                            Box(modifier = GlanceModifier.defaultWeight()) {
                                WidgetLabel(
                                    "${data.selfName} + ${data.partnerName}",
                                    data.fg(Nest.mutedOnLight),
                                )
                            }
                        }
                        Text(
                            "${data.daysTogether} days",
                            style = TextStyle(
                                color = ColorProvider(data.fg(Nest.ink)),
                                fontSize = 42.sp,
                                fontWeight = FontWeight.Bold,
                            ),
                            maxLines = 1,
                        )
                    }
                }
                StreakPill(
                    data.streakDays,
                    data.streakSelfDone,
                    data.streakPartnerDone,
                )
            }
            Spacer(GlanceModifier.height(12.dp))
            // Hide-text honoured here too (audit M3).
            val noteBody = when {
                data.hideText -> "$noteFrom left you a note."
                data.noteText.isNotBlank() -> data.noteText
                else -> "No note yet."
            }
            Text(
                noteBody,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 21.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 3,
            )
            Spacer(GlanceModifier.height(4.dp))
            val meta = listOf("Note from $noteFrom", relativeTime(data.noteAtMs))
                .filter { it.isNotBlank() }
                .joinToString(" · ")
            WidgetSub(meta, data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            // Facts, not actions: plan countdown and distance are read-only
            // pills (one-action rule). Both are opt-in data, so either can
            // be absent and the row collapses.
            val facts = buildList {
                if (data.nextPlanAtMs > 0L) add("Plan · ${daysUntil(data.nextPlanAtMs)}")
                if (data.distanceKm >= 0) add(formatDistance(data.distanceKm))
            }
            if (facts.isNotEmpty()) {
                Row(modifier = GlanceModifier.fillMaxWidth()) {
                    facts.forEachIndexed { index, fact ->
                        if (index > 0) Spacer(GlanceModifier.width(8.dp))
                        // 8% of the readable text colour over the card: a
                        // subtle chip in every theme, custom or default.
                        Pill(
                            label = fact,
                            background = data.fg(Nest.ink).copy(alpha = 0.08f),
                            textColor = data.fg(Nest.ink),
                            fontSize = 13,
                        )
                    }
                }
                Spacer(GlanceModifier.height(8.dp))
            }
            Row(modifier = GlanceModifier.fillMaxWidth()) {
                // One primary action: the thing that needs you today. Draw
                // stays reachable as a quiet text link, never a second button.
                ActionPill(
                    label = primaryLabel,
                    background = data.fg(Nest.ink),
                    textColor = data.pillInk(Nest.paper),
                    action = openApp(context, primaryTarget),
                    modifier = GlanceModifier.defaultWeight(),
                )
                Spacer(GlanceModifier.width(8.dp))
                Text(
                    "Draw",
                    modifier = GlanceModifier
                        .clickable(openApp(context, "canvas"))
                        .padding(horizontal = 10.dp, vertical = 11.dp),
                    style = TextStyle(
                        color = ColorProvider(data.fg(Nest.mutedOnLight)),
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                    maxLines = 1,
                )
            }
        }
    }
}

class MegaReceiver : HomeWidgetGlanceWidgetReceiver<MegaWidget>() {
    override val glanceAppWidget = MegaWidget()
}

@Composable
private fun StreakPill(streakDays: Int, selfDone: Boolean, partnerDone: Boolean) {
    val label = if (streakDays == 1) "1 day streak" else "$streakDays-day streak"
    Box(
        modifier = GlanceModifier
            .background(Nest.citron)
            .cornerRadius(999.dp)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Row(verticalAlignment = Alignment.Vertical.CenterVertically) {
            Text(
                label,
                style = TextStyle(
                    color = ColorProvider(Nest.ink),
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 1,
            )
            Spacer(GlanceModifier.width(6.dp))
            // The two of you, filled once each has shown up today.
            Dot(if (selfDone) Nest.ink else Nest.ink.copy(alpha = 0.22f), 6.dp)
            Spacer(GlanceModifier.width(3.dp))
            Dot(if (partnerDone) Nest.ink else Nest.ink.copy(alpha = 0.22f), 6.dp)
        }
    }
}

@Composable
private fun ActionPill(
    label: String,
    background: Color,
    textColor: Color,
    action: Action,
    modifier: GlanceModifier,
) {
    Box(
        modifier = modifier
            .background(background)
            .cornerRadius(999.dp)
            .clickable(action)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            style = TextStyle(
                color = ColorProvider(textColor),
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            ),
            maxLines = 1,
        )
    }
}
