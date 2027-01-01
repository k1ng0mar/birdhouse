/// Pairing invite links (spec Flow A): one code, three doors — typed,
/// scanned, or opened as a link. The link and the QR carry the same
/// single-use, 24-hour code as the typed one; nothing new is minted here
/// and no new server route is needed (pairing/create + pairing/join).
///
/// Invite format: `birdhouse://pair/CODE`. Parsing normalises case and
/// separators exactly like the server (security::normalise_code) and
/// refuses anything that is not an 8-character alphanumeric code, so a
/// random QR or link is never turned into a join attempt. https
/// universal links stay [ADD: domain + hosted page]; this project ships
/// Android only, so the custom scheme is the honest door.
library;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'feel.dart';
import 'theme.dart';
import 'ui_kit.dart';

const _pairScheme = 'birdhouse';
const _pairHost = 'pair';

/// Uppercase alphanumeric only, matching the server's normalisation.
String normalisePairCode(String input) =>
    input.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

/// The invite link for [code], ready for a QR or a share sheet.
String buildPairLink(String code) =>
    '$_pairScheme://$_pairHost/${normalisePairCode(code)}';

/// Reads a scanned or opened invite. Accepts a full pair link or a bare
/// code; returns the normalised 8-character code, or null when the input
/// is not an invite.
String? parsePairLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  var candidate = trimmed;
  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.hasScheme) {
    if (uri.scheme != _pairScheme || uri.host != _pairHost) return null;
    if (uri.pathSegments.isEmpty) return null;
    candidate = uri.pathSegments.first;
  }
  final code = normalisePairCode(candidate);
  if (code.length != 8) return null;
  return code;
}

/// The invite QR: the pair link as a scannable code on a quiet white
/// card (readers need the light background).
class PairQrView extends StatelessWidget {
  final String code;
  final double size;

  const PairQrView({super.key, required this.code, this.size = 196});

  @override
  Widget build(BuildContext context) {
    final total = size + 24; // the card's 12dp padding on each side
    return Semantics(
      label: 'Invite QR code for $code',
      // Tight constraints short-circuit intrinsic height queries, so the
      // QR's internal LayoutBuilder never meets an ancestor
      // IntrinsicHeight (the auth pages use one) — that combination
      // crashes debug layout.
      child: SizedBox(
        width: total,
        height: total,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Nest.n0,
            borderRadius: BorderRadius.circular(NestRadii.card),
          ),
          child: QrImageView(
            data: buildPairLink(code),
            size: size,
            padding: EdgeInsets.zero,
            backgroundColor: Nest.n0,
            semanticsLabel: 'Invite QR code',
          ),
        ),
      ),
    );
  }
}

/// Shares the invite: the link, plus the code as a fallback for a partner
/// who would rather type it.
Future<void> sharePairInvite(String code) => SharePlus.instance.share(
  ShareParams(
    text:
        'Join my Birdhouse house: ${buildPairLink(code)}\n\n'
        'Or open Birdhouse, sign in, and enter invite code: $code',
  ),
);

/// Opens the scanner; returns the scanned code, or null when cancelled or
/// the camera is unavailable. The manual code field is always the
/// fallback, and nothing is joined until the user taps Pair.
Future<String?> scanPairCode(BuildContext context) =>
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const _PairScannerPage()));

class _PairScannerPage extends StatefulWidget {
  const _PairScannerPage();

  @override
  State<_PairScannerPage> createState() => _PairScannerPageState();
}

class _PairScannerPageState extends State<_PairScannerPage> {
  final _controller = MobileScannerController();
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final code = parsePairLink(barcode.rawValue ?? '');
      // Not an invite: keep scanning rather than joining a garbage frame.
      if (code == null) continue;
      _handled = true;
      Feel.play(Sfx.confirm);
      Navigator.of(context).pop(code);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 24, 8),
              child: Row(
                children: [
                  Semantics(
                    button: true,
                    label: 'Cancel scanning',
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).pop(null),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Icon(
                          Icons.close,
                          size: 26,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Scan the invite QR',
                      style: Nest.ui(
                        17,
                        22,
                        FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(NestRadii.card),
                  child: MobileScanner(
                    controller: _controller,
                    onDetect: _onDetect,
                    placeholderBuilder: (context) =>
                        const Center(child: NestSpinner()),
                    errorBuilder: (context, error) => _CameraFallback(
                      onManual: () => Navigator.of(context).pop(null),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'Point the camera at your partner\'s invite QR. Nothing is '
                'joined until you tap Pair.',
                textAlign: TextAlign.center,
                style: Nest.ui(
                  13,
                  18,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

/// Camera denied or unavailable: say so plainly and hand back to the
/// manual code field. No invented recovery path.
class _CameraFallback extends StatelessWidget {
  final VoidCallback onManual;

  const _CameraFallback({required this.onManual});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              Icons.photo_camera_outlined,
              size: 40,
              color: colors.mutedForeground,
            ),
            const SizedBox(height: 12),
            Text(
              'Camera unavailable',
              textAlign: TextAlign.center,
              style: Nest.display(
                20,
                26,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Birdhouse could not open the camera. You can still enter '
              'the invite code by hand.',
              textAlign: TextAlign.center,
              style: Nest.ui(
                14,
                20,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 16),
            AppButton(
              'Enter the code instead',
              primary: false,
              onTap: onManual,
            ),
          ],
        ),
      ),
    );
  }
}
