import 'package:shared_preferences/shared_preferences.dart';

import 'package:material_ui/material_ui.dart';

/// purpleLog's purple, used for its menu button.
const Color purpleLogPurple = Color(0xFF8E44AD);

/// Nothing to stop on the web.
Future<void> shutdownPurpleLog() async {}

/// The web version of Elastic can't run purpleLog.exe.
class PurpleLogPage extends StatelessWidget {
  final SharedPreferences preferences;

  const PurpleLogPage({super.key, required this.preferences});

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      'purpleLog runs in the Windows desktop version of Elastic.',
      style: Theme.of(context).textTheme.titleMedium,
      textAlign: TextAlign.center,
    ),
  );
}
