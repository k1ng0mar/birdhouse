import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'home_page.dart';
import 'theme.dart';

void main() {
  runApp(const BirdhouseApp());
}

class BirdhouseApp extends StatelessWidget {
  const BirdhouseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Birdhouse',
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final brightness = MediaQuery.platformBrightnessOf(context);
        return FTheme(
          data: Nest.themeData(brightness),
          child: child!,
        );
      },
      home: const BirdhouseShell(),
    );
  }
}

class BirdhouseShell extends StatefulWidget {
  const BirdhouseShell({super.key});

  @override
  State<BirdhouseShell> createState() => _BirdhouseShellState();
}

class _BirdhouseShellState extends State<BirdhouseShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      const HomePage(),
      const _StubPage(title: 'Draw', note: 'Canvas and love notes land here.'),
      const _StubPage(title: 'Talk', note: 'Quizzes and discussions land here.'),
      const _StubPage(title: 'Plans', note: 'Date ideas, plans and memories land here.'),
      const _StubPage(title: 'Profile', note: 'Partner, widgets and settings land here.'),
    ];
    return FScaffold(
      childPad: false,
      footer: FBottomNavigationBar(
        index: _tab,
        onChange: (i) => setState(() => _tab = i),
        children: const [
          FBottomNavigationBarItem(icon: Icon(Icons.home_outlined), label: Text('Home')),
          FBottomNavigationBarItem(icon: Icon(Icons.gesture), label: Text('Draw')),
          FBottomNavigationBarItem(icon: Icon(Icons.chat_bubble_outline), label: Text('Talk')),
          FBottomNavigationBarItem(icon: Icon(Icons.calendar_today_outlined), label: Text('Plans')),
          FBottomNavigationBarItem(icon: Icon(Icons.person_outline), label: Text('Profile')),
        ],
      ),
      child: SafeArea(child: pages[_tab]),
    );
  }
}

class _StubPage extends StatelessWidget {
  final String title;
  final String note;
  const _StubPage({required this.title, required this.note});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: .min,
          children: [
            Text(title, style: Nest.display(28, 34, .w700, color: colors.foreground)),
            const SizedBox(height: 8),
            Text(
              note,
              textAlign: TextAlign.center,
              style: Nest.ui(16, 24, .w400, color: colors.mutedForeground),
            ),
          ],
        ),
      ),
    );
  }
}
