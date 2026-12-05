import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  final VoidCallback onApiSettings;
  const SettingsScreen({required this.onApiSettings, super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _packageInfo = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const PageHeading('설정'),
      Panel(
        child: Column(
          children: [
            ListTile(
              title: const Text('앱 버전'),
              trailing: FutureBuilder<PackageInfo>(
                future: _packageInfo,
                builder: (context, snapshot) {
                  if (snapshot.hasError) return const Text('확인할 수 없음');
                  return Text(snapshot.data?.version ?? '불러오는 중');
                },
              ),
            ),
            ListTile(
              title: const Text('API 설정'),
              trailing: const Icon(Icons.chevron_right),
              onTap: widget.onApiSettings,
            ),
          ],
        ),
      ),
    ],
  );
}
