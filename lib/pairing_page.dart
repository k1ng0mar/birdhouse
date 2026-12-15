import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'app_config.dart';
import 'theme.dart';

/// Pairing: invite code first, no account wall. Creating a code and joining
/// with one both land in the shell; backend wiring replaces the callbacks.
class PairingPage extends StatefulWidget {
  final VoidCallback onPaired;
  const PairingPage({super.key, required this.onPaired});

  @override
  State<PairingPage> createState() => _PairingPageState();
}

class _PairingPageState extends State<PairingPage> {
  bool _joining = false;
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Spacer(),
                      const Center(child: BirdhouseMark(size: 88)),
                      const SizedBox(height: 20),
                      const Center(child: Wordmark(size: 34)),
                      const SizedBox(height: 8),
                      Text(
                        AppConfig.tagline,
                        textAlign: TextAlign.center,
                        style: Nest.ui(
                          16,
                          22,
                          FontWeight.w500,
                          color: colors.mutedForeground,
                        ),
                      ),
                      const Spacer(),
                      if (_joining) ...[
                        TextField(
                          controller: _code,
                          textCapitalization: TextCapitalization.characters,
                          textAlign: TextAlign.center,
                          maxLength: 6,
                          style: Nest.display(
                            28,
                            34,
                            FontWeight.w800,
                            color: colors.foreground,
                          ),
                          decoration: InputDecoration(
                            hintText: 'ABC123',
                            counterText: '',
                            filled: true,
                            fillColor: colors.muted,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        _PrimaryButton(
                          label: 'Join your partner',
                          onTap: widget.onPaired,
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () => setState(() => _joining = false),
                          child: const Text('Back'),
                        ),
                      ] else ...[
                        _PrimaryButton(
                          label: 'Create our house',
                          onTap: widget.onPaired,
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () => setState(() => _joining = true),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(54),
                            shape: const StadiumBorder(),
                            side: BorderSide(color: colors.border),
                            foregroundColor: colors.foreground,
                          ),
                          child: Text(
                            'I have a code',
                            style: Nest.ui(16, 20, FontWeight.w600),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Text(
                        'Invite codes expire in 24 hours.',
                        textAlign: TextAlign.center,
                        style: Nest.ui(
                          13,
                          18,
                          FontWeight.w500,
                          color: colors.mutedForeground,
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _PrimaryButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        backgroundColor: colors.foreground,
        foregroundColor: colors.background,
        shape: const StadiumBorder(),
      ),
      child: Text(label, style: Nest.ui(16, 20, FontWeight.w600)),
    );
  }
}
