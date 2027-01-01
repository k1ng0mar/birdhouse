import 'package:material_ui/material_ui.dart';

import 'ui_kit.dart';

/// The MatchSheet (ruling R-2): shown only after the server confirms the
/// match AND the bucket commit — never from a local guess or a timestamp.
/// "Plan this date" lives on the bucket detail, never implied here.
enum MatchAction { viewBucket, keepBrowsing }

/// Opens the sheet; returns the chosen next step, or null when dismissed.
Future<MatchAction?> showMatchSheet(BuildContext context, String title) {
  return showAppSheet<MatchAction>(
    context,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            'You both liked "$title"',
            body: 'On your shared bucket list.',
            // Idea titles run to 200 characters; the sentence stays whole
            // but never fills the sheet.
            titleMaxLines: 3,
          ),
          const SizedBox(height: 20),
          AppButton(
            'View bucket',
            onTap: () =>
                Navigator.of(sheetContext).pop(MatchAction.viewBucket),
          ),
          const SizedBox(height: 10),
          AppButton(
            'Keep browsing',
            primary: false,
            onTap: () =>
                Navigator.of(sheetContext).pop(MatchAction.keepBrowsing),
          ),
        ],
      ),
    ),
  );
}
