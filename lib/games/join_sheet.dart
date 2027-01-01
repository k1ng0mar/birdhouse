import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../theme.dart';
import '../ui_kit.dart';
import 'game_link.dart';
import 'games_page.dart';

/// The Join sheet (ruling R-17), within the existing lobby scope: one
/// confirmation before joining a partner's invite — the game and the
/// house named — then a distinct, honest state for every failure the
/// server can actually report: expired (not found), no-longer-open
/// (invalid state: already joined or withdrawn), offline, and a generic
/// error, each with its next step. Code/link entry stays [ADD: server
/// route]; invites arrive from the partner and are listed in the lobby.
///
/// Returns the joined link, or null when the sheet closed without
/// joining. Errors are shown inside the sheet, never as a lost toast.
Future<GameLink?> showJoinSheet(BuildContext context, GameInfo g) {
  return showAppSheet<GameLink>(
    context,
    builder: (sheetContext) => _JoinBody(
      game: g,
      onJoined: (link) => Navigator.of(sheetContext).pop(link),
      onClose: () => Navigator.of(sheetContext).pop(null),
    ),
  );
}

enum _JoinPhase { confirm, busy, failed }

class _JoinBody extends StatefulWidget {
  final GameInfo game;
  final ValueChanged<GameLink> onJoined;
  final VoidCallback onClose;

  const _JoinBody({
    required this.game,
    required this.onJoined,
    required this.onClose,
  });

  @override
  State<_JoinBody> createState() => _JoinBodyState();
}

class _JoinBodyState extends State<_JoinBody> {
  _JoinPhase _phase = _JoinPhase.confirm;
  String _error = '';
  bool _retryable = false;

  Future<void> _join() async {
    setState(() => _phase = _JoinPhase.busy);
    try {
      final link = await GameLink.join(widget.game.id);
      if (!mounted) {
        link.close();
        return;
      }
      widget.onJoined(link);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _JoinPhase.failed;
        // Map only what the server actually reports (games_accept):
        // not_found, invalid_state, offline; anything else stays generic.
        switch (e.code) {
          case 'offline':
            _error = 'Offline. Nothing is sent until you reconnect.';
            _retryable = true;
          case 'not_found':
            _error =
                'This invite has expired or is not for your house. '
                'Ask ${Couple.partnerName} to send a new one.';
            _retryable = false;
          case 'invite_expired':
            _error =
                'This invite has expired. Ask ${Couple.partnerName} '
                'to send a new one.';
            _retryable = false;
          case 'invalid_state':
            _error =
                'This invite is no longer open. It may already be joined '
                'or was withdrawn.';
            _retryable = false;
          default:
            _error = e.message;
            _retryable = true;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _JoinPhase.failed;
        _error = 'Could not join. Try again.';
        _retryable = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final house = Couple.houseName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            gameTitle(widget.game.kind),
            body:
                '${Couple.partnerName} invited you'
                '${house != null && house.isNotEmpty ? ' to $house' : ''}.',
          ),
          const SizedBox(height: 20),
          if (_phase == _JoinPhase.failed) ...[
            Text(
              _error,
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (_phase == _JoinPhase.busy)
            const Center(child: NestSpinner())
          else if (_phase == _JoinPhase.failed && _retryable)
            AppButton('Try again', onTap: _join)
          else if (_phase == _JoinPhase.confirm)
            AppButton('Join', onTap: _join),
          if (_phase != _JoinPhase.busy) ...[
            const SizedBox(height: 10),
            AppButton(
              _phase == _JoinPhase.failed ? 'Close' : 'Not now',
              primary: false,
              onTap: widget.onClose,
            ),
          ],
        ],
      ),
    );
  }
}
