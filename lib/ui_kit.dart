import 'dart:async';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'copy/copy.dart';
import 'feel.dart';
import 'theme.dart';

/// The app's own overlays. Nothing here borrows the platform's dialogs,
/// pickers or snackbars: every sheet is drawn in Nest tokens and slides
/// up from the bottom, where a thumb already is.

/// Opens a bottom sheet holding [builder]'s content. Dismissed by a tap
/// outside, a drag down, or the back gesture; returns what the sheet pops.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  Feel.play(Sfx.open, haptic: false);
  return Navigator.of(context).push<T>(_SheetRoute<T>(builder: builder));
}

class _SheetRoute<T> extends PopupRoute<T> {
  final WidgetBuilder builder;
  _SheetRoute({required this.builder});

  @override
  Color? get barrierColor => const Color(0x8C000000);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Close';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _SheetFrame(
    route: this,
    child: Builder(builder: builder),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return SlideTransition(
      position: Tween(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(curve),
      child: child,
    );
  }
}

class _SheetFrame extends StatefulWidget {
  final _SheetRoute<dynamic> route;
  final Widget child;
  const _SheetFrame({required this.route, required this.child});

  @override
  State<_SheetFrame> createState() => _SheetFrameState();
}

class _SheetFrameState extends State<_SheetFrame> {
  double _drag = 0;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final insets = MediaQuery.of(context).viewInsets.bottom;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Transform.translate(
        offset: Offset(0, _drag),
        child: Padding(
          padding: EdgeInsets.only(bottom: insets),
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              width: double.infinity,
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.88,
              ),
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragUpdate: (d) => setState(
                        () => _drag = (_drag + d.delta.dy).clamp(0, 600),
                      ),
                      onVerticalDragEnd: (d) {
                        if (_drag > 90 || (d.primaryVelocity ?? 0) > 700) {
                          Navigator.of(context).maybePop();
                        } else {
                          setState(() => _drag = 0);
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 10, 0, 6),
                        child: Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: colors.border,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Flexible(child: widget.child),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sheet's heading and body copy, laid out the same everywhere.
class SheetHeader extends StatelessWidget {
  final String title;
  final String? body;
  // Caps a long title (a 200-character idea name must not fill the sheet).
  final int? titleMaxLines;

  const SheetHeader(this.title, {super.key, this.body, this.titleMaxLines});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: titleMaxLines,
          overflow: titleMaxLines == null
              ? TextOverflow.clip
              : TextOverflow.ellipsis,
          style: Nest.display(
            24,
            28,
            FontWeight.w800,
            color: colors.foreground,
          ),
        ),
        if (body != null) ...[
          const SizedBox(height: 8),
          Text(
            body!,
            style: Nest.ui(
              15,
              21,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ],
    );
  }
}

/// The house button: black pill (primary), muted pill (secondary), or red
/// text for a destructive choice. A spinner replaces the label while busy.
/// d3motion press response: compression at the contact point, 100ms down
/// and 150ms back. Reduced motion gets an opacity dip instead of the scale.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.behavior = HitTestBehavior.opaque,
    this.dip = 0.97,
  });

  final Widget child;
  final VoidCallback? onTap;
  final HitTestBehavior behavior;
  final double dip;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 100),
    reverseDuration: const Duration(milliseconds: 150),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _press,
    curve: const Cubic(0.4, 0, 0.2, 1),
    reverseCurve: const Cubic(0.22, 0.8, 0.2, 1),
  );

  @override
  void dispose() {
    _press.dispose();
    _curve.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (widget.onTap == null) return child;
    final reduce = MediaQuery.disableAnimationsOf(context);
    // Listener, not onTapDown: the tap recognizer waits out the 100ms
    // press deadline before it fires, which would delay the contact
    // response past the point of feeling like contact.
    return Listener(
      behavior: widget.behavior,
      onPointerDown: (_) => _press.forward(),
      onPointerUp: (_) => _press.reverse(),
      onPointerCancel: (_) => _press.reverse(),
      child: GestureDetector(
      behavior: widget.behavior,
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _press,
        builder: (context, child) {
          final t = _curve.value;
          if (reduce) return Opacity(opacity: 1 - 0.08 * t, child: child);
          return Transform.scale(
            scale: 1 - (1 - widget.dip) * t,
            child: child,
          );
        },
        child: child,
      ),
      ),
    );
  }
}

class AppButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool destructive;
  final bool busy;
  const AppButton(
    this.label, {
    super.key,
    this.onTap,
    this.primary = true,
    this.destructive = false,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final enabled = onTap != null && !busy;
    final bg = destructive
        ? (primary ? colors.destructive : colors.muted)
        : primary
        ? colors.foreground
        : colors.muted;
    final fg = destructive && !primary
        ? colors.destructive
        : primary
        ? colors.background
        : colors.foreground;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Pressable(
        onTap: enabled
            ? () {
                Feel.play(Sfx.tap);
                onTap!();
              }
            : null,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: enabled || busy ? 1 : 0.45,
          child: Container(
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: busy
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  )
                : Text(
                    label,
                    style: Nest.ui(16, 20, FontWeight.w700, color: fg),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Asks a yes or no question. True only when [confirm] was tapped.
Future<bool> confirmSheet(
  BuildContext context, {
  required String title,
  String? body,
  required String confirm,
  String cancel = 'Cancel',
  bool destructive = false,
}) async {
  final ok = await showAppSheet<bool>(
    context,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(title, body: body),
          const SizedBox(height: 22),
          AppButton(
            confirm,
            destructive: destructive,
            onTap: () => Navigator.of(context).pop(true),
          ),
          const SizedBox(height: 10),
          AppButton(
            cancel,
            primary: false,
            onTap: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    ),
  );
  return ok ?? false;
}

/// Compact sync/freshness chrome (spec phase 2/3 primitive). States how
/// fresh the data is and, when the caller reports offline, says so honestly
/// (R-3): "Offline. Nothing is sent until you reconnect." Stale data is
/// labelled, never presented as live. The caller owns connectivity state;
/// this widget never implies a connection it cannot prove.
class NestSyncBar extends StatelessWidget {
  final bool offline;
  final DateTime? lastUpdated;
  final String offlineMessage;
  final EdgeInsetsGeometry margin;

  const NestSyncBar({
    super.key,
    required this.offline,
    this.lastUpdated,
    this.offlineMessage = Copy.offlineMessage,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    if (!offline && lastUpdated == null) return const SizedBox.shrink();
    final ago = lastUpdated == null ? null : _formatAgo(lastUpdated!);
    final text = offline
        ? '$offlineMessage${ago == null ? '' : ' Last updated $ago.'}'
        : 'Last updated $ago.';
    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: offline ? colors.muted : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          if (offline)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Icon(
                Icons.cloud_off_outlined,
                size: 16,
                color: colors.mutedForeground,
              ),
            ),
          Expanded(
            child: Text(
              text,
              style: Nest.ui(
                13,
                18,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatAgo(DateTime then) {
  final d = DateTime.now().difference(then);
  if (d.inSeconds < 45) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}

/// One calm inline load-error row with a 48dp retry (spec phase 2 core
/// primitive). Names the failed action and gives the next step; load
/// failures are never toast-only or silent. Every surface shares this one
/// pattern instead of hand-rolling its own error row.
class NestErrorRow extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final String retryLabel;
  final String semanticsLabel;
  final EdgeInsetsGeometry margin;

  const NestErrorRow({
    super.key,
    required this.message,
    required this.onRetry,
    this.retryLabel = 'Retry',
    this.semanticsLabel = 'Retry loading',
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      margin: margin,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: Nest.ui(
                14,
                19,
                FontWeight.w600,
                color: colors.foreground,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: semanticsLabel,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRetry,
              child: SizedBox(
                width: NestTargets.minTouch,
                height: NestTargets.minTouch,
                child: Center(
                  child: Text(
                    retryLabel,
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w700,
                      color: colors.foreground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for one piece of text. Returns the trimmed text, or null when the
/// sheet was dismissed. [allowEmpty] lets an empty answer through.
Future<String?> promptSheet(
  BuildContext context, {
  required String title,
  String? body,
  String? hint,
  String initial = '',
  required String action,
  int maxLength = 500,
  int maxLines = 1,
  bool allowEmpty = false,
  bool obscure = false,
  TextInputType? keyboard,
}) => showAppSheet<String>(
  context,
  builder: (context) => _PromptBody(
    title: title,
    body: body,
    hint: hint,
    initial: initial,
    action: action,
    maxLength: maxLength,
    maxLines: maxLines,
    allowEmpty: allowEmpty,
    obscure: obscure,
    keyboard: keyboard,
  ),
);

class _PromptBody extends StatefulWidget {
  final String title;
  final String? body;
  final String? hint;
  final String initial;
  final String action;
  final int maxLength;
  final int maxLines;
  final bool allowEmpty;
  final bool obscure;
  final TextInputType? keyboard;
  const _PromptBody({
    required this.title,
    required this.body,
    required this.hint,
    required this.initial,
    required this.action,
    required this.maxLength,
    required this.maxLines,
    required this.allowEmpty,
    required this.obscure,
    required this.keyboard,
  });

  @override
  State<_PromptBody> createState() => _PromptBodyState();
}

class _PromptBodyState extends State<_PromptBody> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty && !widget.allowEmpty) return;
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(widget.title, body: widget.body),
          const SizedBox(height: 16),
          AppTextField(
            controller: _controller,
            hint: widget.hint,
            autofocus: true,
            maxLength: widget.maxLength,
            maxLines: widget.maxLines,
            obscure: widget.obscure,
            keyboard: widget.keyboard,
            onSubmitted: widget.maxLines == 1 ? (_) => _submit() : null,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          AppButton(
            widget.action,
            onTap: _controller.text.trim().isEmpty && !widget.allowEmpty
                ? null
                : _submit,
          ),
        ],
      ),
    );
  }
}

/// A text field in the house style: a muted, rounded well with no
/// underline, no floating label and no counter.
class AppTextField extends StatelessWidget {
  final TextEditingController controller;
  final String? hint;
  final bool autofocus;
  final int? maxLength;
  final int maxLines;
  final int? minLines;
  final bool obscure;
  final TextInputType? keyboard;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final FocusNode? focusNode;
  final TextInputAction? action;

  const AppTextField({
    super.key,
    required this.controller,
    this.hint,
    this.autofocus = false,
    this.maxLength,
    this.maxLines = 1,
    this.minLines,
    this.obscure = false,
    this.keyboard,
    this.onSubmitted,
    this.onChanged,
    this.focusNode,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(18),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        maxLength: maxLength,
        maxLines: obscure ? 1 : maxLines,
        minLines: minLines,
        obscureText: obscure,
        keyboardType: keyboard,
        textInputAction: action,
        onSubmitted: onSubmitted,
        onChanged: onChanged,
        cursorColor: colors.foreground,
        style: Nest.ui(16, 22, FontWeight.w500, color: colors.foreground),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: Nest.ui(
            16,
            22,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
          border: InputBorder.none,
          counterText: '',
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }
}

/// Picks one of [options] (label, value). Returns the value, or null.
Future<T?> chooseSheet<T>(
  BuildContext context, {
  required String title,
  required List<(String, T)> options,
  T? selected,
}) => showAppSheet<T>(
  context,
  builder: (context) {
    final colors = context.theme.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(title),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final (label, value) in options)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      Feel.play(Sfx.select);
                      Navigator.of(context).pop(value);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: Nest.ui(
                                17,
                                22,
                                value == selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: colors.foreground,
                              ),
                            ),
                          ),
                          if (value == selected)
                            Icon(Icons.check, color: colors.foreground),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  },
);

/// Picks a day on the app's own calendar. Returns midnight local time of
/// the chosen day, or null when dismissed.
Future<DateTime?> pickDateSheet(
  BuildContext context, {
  required String title,
  DateTime? initial,
  DateTime? first,
  DateTime? last,
}) => showAppSheet<DateTime>(
  context,
  builder: (context) =>
      _DateBody(title: title, initial: initial, first: first, last: last),
);

class _DateBody extends StatefulWidget {
  final String title;
  final DateTime? initial;
  final DateTime? first;
  final DateTime? last;
  const _DateBody({
    required this.title,
    required this.initial,
    required this.first,
    required this.last,
  });

  @override
  State<_DateBody> createState() => _DateBodyState();
}

class _DateBodyState extends State<_DateBody> {
  late DateTime? _picked = widget.initial;

  @override
  Widget build(BuildContext context) {
    final start = widget.first ?? DateTime(1970);
    // FCalendar's end is exclusive.
    final end = (widget.last ?? DateTime(2100)).add(const Duration(days: 1));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: SheetHeader(widget.title),
          ),
          const SizedBox(height: 12),
          FCalendar(
            control: FCalendarControl.managedDate(
              initial: widget.initial,
              toggleable: false,
              onChange: (d) {
                Feel.play(Sfx.tick);
                setState(() => _picked = d);
              },
            ),
            start: start,
            end: end,
            initialMonth: widget.initial ?? DateTime.now(),
          ),
          const SizedBox(height: 14),
          AppButton(
            'Done',
            onTap: _picked == null
                ? null
                : () => Navigator.of(
                    context,
                  ).pop(DateTime(_picked!.year, _picked!.month, _picked!.day)),
          ),
        ],
      ),
    );
  }
}

/// Picks a time of day on a wheel. Returns null when dismissed.
Future<TimeOfDay?> pickTimeSheet(
  BuildContext context, {
  required String title,
  TimeOfDay? initial,
}) => showAppSheet<TimeOfDay>(
  context,
  builder: (context) => _TimeBody(title: title, initial: initial),
);

class _TimeBody extends StatefulWidget {
  final String title;
  final TimeOfDay? initial;
  const _TimeBody({required this.title, required this.initial});

  @override
  State<_TimeBody> createState() => _TimeBodyState();
}

class _TimeBodyState extends State<_TimeBody> {
  late FTime _time = FTime(
    widget.initial?.hour ?? 19,
    widget.initial?.minute ?? 0,
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(widget.title),
          const SizedBox(height: 12),
          SizedBox(
            height: 200,
            child: FTimePicker(
              hour24: MediaQuery.of(context).alwaysUse24HourFormat,
              minuteInterval: 1,
              control: FTimePickerControl.managed(
                initial: _time,
                onChange: (t) {
                  Feel.buzz(Buzz.tick);
                  _time = t;
                },
              ),
            ),
          ),
          const SizedBox(height: 14),
          AppButton(
            'Done',
            onTap: () =>
                Navigator.of(context)
                    .pop(TimeOfDay(hour: _time.hour, minute: _time.minute)),
          ),
        ],
      ),
    );
  }
}

/// A short message that rises from the bottom and leaves on its own.
/// One at a time: a new one replaces the one showing.
void showAppToast(BuildContext context, String message) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _toast?.remove();
  final entry = OverlayEntry(builder: (_) => _Toast(message: message));
  _toast = entry;
  overlay.insert(entry);
  Timer(const Duration(milliseconds: 2600), () {
    if (_toast == entry) {
      entry.remove();
      _toast = null;
    }
  });
}

OverlayEntry? _toast;

class _Toast extends StatelessWidget {
  final String message;
  const _Toast({required this.message});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewPadding.bottom + 96;
    return Positioned(
      left: 24,
      right: 24,
      bottom: bottom,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, (1 - t) * 16),
              child: child,
            ),
          ),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              decoration: BoxDecoration(
                color: Nest.n900,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: Nest.ui(15, 20, FontWeight.w600, color: Nest.n0),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One canonical status pill (spec phase 3): short state labels in the
/// house vocabulary — "Your turn", "Sealed. Waiting for …", "Both answers
/// are open." — so a waiting state reads the same on every screen and
/// clears the moment the underlying server state changes. Tone reinforces
/// the label; colour is never the only carrier of meaning.
enum StatusTone { neutral, attention, done }

class StatusPill extends StatelessWidget {
  final String label;
  final StatusTone tone;
  final IconData? icon;
  // Optional overrides for pills sitting on a coloured surface, where the
  // tone's own fill would blend into the background.
  final Color? fill;
  final Color? ink;

  const StatusPill({
    super.key,
    required this.label,
    this.tone = StatusTone.neutral,
    this.icon,
    this.fill,
    this.ink,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final (toneFill, toneInk) = switch (tone) {
      StatusTone.neutral => (colors.muted, colors.mutedForeground),
      StatusTone.attention => (Nest.partnerA(context), Nest.n0),
      StatusTone.done => (colors.foreground, colors.background),
    };
    final fillColor = fill ?? toneFill;
    final inkColor = ink ?? toneInk;
    return Semantics(
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: fillColor,
          borderRadius: BorderRadius.circular(NestRadii.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: inkColor),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                label,
                style: Nest.ui(13, 17, FontWeight.w700, color: inkColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Partner presence as one dot (spec phase 3): online, offline, or unknown
/// when the app cannot prove either. Every state exposes a semantics label.
enum PresenceState { online, offline, unknown }

class PresenceDot extends StatelessWidget {
  final PresenceState state;
  final double size;
  final String? semanticsLabel;

  const PresenceDot({
    super.key,
    required this.state,
    this.size = 9,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final color = switch (state) {
      PresenceState.online => Nest.online(context),
      PresenceState.offline => colors.mutedForeground,
      PresenceState.unknown => colors.border,
    };
    final label =
        semanticsLabel ??
        switch (state) {
          PresenceState.online => 'Partner online',
          PresenceState.offline => 'Partner offline',
          PresenceState.unknown => 'Presence unknown',
        };
    return Semantics(
      label: label,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

/// The one loading spinner (spec phase 3): small, in Nest tokens, with a
/// semantics label. Reduce-motion gets a static dot instead of a spin.
class NestSpinner extends StatelessWidget {
  final double size;
  final Color? color;
  final String semanticsLabel;

  const NestSpinner({
    super.key,
    this.size = 20,
    this.color,
    this.semanticsLabel = 'Loading',
  });

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final c = color ?? context.theme.colors.mutedForeground;
    if (reduce) {
      return Semantics(
        label: semanticsLabel,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
      );
    }
    return Semantics(
      label: semanticsLabel,
      child: SizedBox(
        width: size,
        height: size,
        child: CircularProgressIndicator(strokeWidth: 2, color: c),
      ),
    );
  }
}

/// A static loading placeholder block (spec phase 3): last-known content
/// renders first and unknown content is a quiet block, never a blank card
/// and never invented data. No shimmer — static by design, so
/// reduce-motion needs no special case.
class NestSkeleton extends StatelessWidget {
  final double width;
  final double height;
  final double radius;
  final Color? color;
  final String semanticsLabel;

  const NestSkeleton({
    super.key,
    required this.width,
    required this.height,
    this.radius = NestRadii.block,
    this.color,
    this.semanticsLabel = 'Loading',
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticsLabel,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: color ?? context.theme.colors.border,
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }
}

/// One navigation destination: icon plus the label that names it.
class NestNavDestination {
  final IconData icon;
  final String label;
  const NestNavDestination(this.icon, this.label);
}

/// The one navigation bar (spec DEC-4): two independent dimensions.
/// Presence is [tucked] — a docked 64dp [bar] or a floating 54dp circle
/// for chrome-hidden moments — and the label policy is `selectedOnly`:
/// icon-only at rest, label on the selected tab. The selected state is
/// shape + label + colour, never colour alone, and every tab keeps a
/// content description in both states. The shell owns the tuck animation
/// (zero-duration under reduce-motion); this widget is the static face.
class NestNavBar extends StatelessWidget {
  final List<NestNavDestination> destinations;
  final int index;
  final ValueChanged<int>? onChange;
  // True renders the floating circle; false renders the docked bar.
  final bool tucked;
  // Tap on the tucked circle: bring the full bar back.
  final VoidCallback? onExpand;

  const NestNavBar({
    super.key,
    required this.destinations,
    required this.index,
    this.onChange,
    this.tucked = false,
    this.onExpand,
  });

  @override
  Widget build(BuildContext context) {
    if (tucked) {
      final colors = context.theme.colors;
      final current = destinations[index];
      return Semantics(
        button: true,
        label: 'Show navigation. Current tab: ${current.label}',
        child: GestureDetector(
          onTap: onExpand,
          child: Container(
            width: NestTargets.navTucked,
            height: NestTargets.navTucked,
            decoration: BoxDecoration(
              color: colors.foreground,
              shape: BoxShape.circle,
            ),
            child: Icon(current.icon, color: colors.background, size: 26),
          ),
        ),
      );
    }
    final colors = context.theme.colors;
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    return Container(
      height: NestTargets.navBar + bottom,
      padding: EdgeInsets.only(bottom: bottom),
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < destinations.length; i++)
            Expanded(child: _tab(context, i, colors)),
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, int i, FColors colors) {
    final d = destinations[i];
    final selected = i == index;
    return Semantics(
      button: true,
      selected: selected,
      label: selected ? '${d.label} tab, selected' : '${d.label} tab',
      child: GestureDetector(
        onTap: onChange == null ? null : () => onChange!(i),
        behavior: HitTestBehavior.opaque,
        child: Center(
          child: AnimatedContainer(
            duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
                ? Duration.zero
                : NestMotion.fast,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? colors.muted : Colors.transparent,
              borderRadius: BorderRadius.circular(NestRadii.pill),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  d.icon,
                  size: 22,
                  color: selected
                      ? colors.foreground
                      : colors.mutedForeground,
                ),
                if (selected) ...[
                  const SizedBox(height: 2),
                  Text(
                    d.label,
                    // One line, always: a wrapped label (large accessibility
                    // font scales) would overflow the 64dp bar.
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: Nest.ui(
                      11,
                      14,
                      FontWeight.w700,
                      color: colors.foreground,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One segmented control (spec R-20 tab-2 model): mutually exclusive
/// views with the selected state as shape + weight + colour, never colour
/// alone. Every segment keeps its label as a content description.
class NestSegmented extends StatelessWidget {
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChange;

  const NestSegmented({
    super.key,
    required this.labels,
    required this.index,
    required this.onChange,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(NestRadii.pill),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                label: labels[i],
                child: GestureDetector(
                  onTap: () => onChange(i),
                  behavior: HitTestBehavior.opaque,
                  child: AnimatedContainer(
                    duration:
                        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
                        ? Duration.zero
                        : NestMotion.fast,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: i == index
                          ? colors.background
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(NestRadii.pill),
                    ),
                    child: Center(
                      child: Text(
                        labels[i],
                        style: Nest.ui(
                          14,
                          18,
                          i == index ? FontWeight.w700 : FontWeight.w500,
                          color: i == index
                              ? colors.foreground
                              : colors.mutedForeground,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
