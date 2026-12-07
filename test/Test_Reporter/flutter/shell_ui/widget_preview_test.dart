import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter/services.dart';

import 'package:commencys/app_shell.dart';
import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/sos/overlays/sos_countdown_dialog.dart';
import 'package:commencys/widgets/voice/voice_report_dialog.dart';

bool _fontsLoaded = false;

Future<void> _loadRealFonts() async {
  if (_fontsLoaded || Platform.environment['CAPTURE_PREVIEWS'] != 'true') return;
  _fontsLoaded = true;

  try {
    final iconFontFile = File(
        r'C:\Users\Reinathan\develop\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf');
    if (iconFontFile.existsSync()) {
      final bytes = iconFontFile.readAsBytesSync();
      final iconLoader = FontLoader('MaterialIcons');
      iconLoader.addFont(Future.value(ByteData.view(bytes.buffer)));
      await iconLoader.load();
    }

    final fontFile = File(r'C:\Windows\Fonts\segoeui.ttf');
    if (fontFile.existsSync()) {
      final bytes = fontFile.readAsBytesSync();
      for (final fontName in [
        'Roboto',
        'Segoe UI',
        'serif',
        'monospace',
        'Arial',
        '.SF Pro Text',
        'sans-serif'
      ]) {
        final fontLoader = FontLoader(fontName);
        fontLoader.addFont(Future.value(ByteData.view(bytes.buffer)));
        await fontLoader.load();
      }
    }
  } on FileSystemException catch (e) {
    debugPrint('Font loading skipped: $e');
  } on Exception catch (e) {
    debugPrint('Font loading note: $e');
  }
}

class _LocalAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final file = File(key);
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      return ByteData.view(bytes.buffer);
    }
    final assetFile = File(key.startsWith('assets/') ? key : 'assets/$key');
    if (assetFile.existsSync()) {
      final bytes = await assetFile.readAsBytes();
      return ByteData.view(bytes.buffer);
    }
    return rootBundle.load(key);
  }
}

Future<void> _renderAndSave(
  WidgetTester tester,
  Widget widget,
  String fileName,
) async {
  await _loadRealFonts();
  tester.view.physicalSize = const Size(412, 892);
  tester.view.devicePixelRatio = 1.0;

  final GlobalKey repaintKey = GlobalKey();

  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: _LocalAssetBundle(),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark().copyWith(
          scaffoldBackgroundColor: const Color(0xFF0B0F14),
        ),
        home: Scaffold(
          backgroundColor: const Color(0xFF0B0F14),
          body: Center(
            child: RepaintBoundary(
              key: repaintKey,
              child: SizedBox(
                width: 412,
                height: 892,
                child: widget,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));

  if (Platform.environment['CAPTURE_PREVIEWS'] == 'true') {
    final RenderRepaintBoundary boundary =
        repaintKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final pngBytes = byteData!.buffer.asUint8List();

    final outDirs = [
      Directory('build/previews'),
      Directory(
          r'C:\Users\Reinathan\.gemini\antigravity-ide\brain\5a10552f-9d6a-4f46-96b0-58f6f3680501'),
    ];

    for (final dir in outDirs) {
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final file = File('${dir.path}/$fileName.png');
      file.writeAsBytesSync(pngBytes);
    }
    debugPrint('SUCCESS: $fileName.png saved (${pngBytes.length} bytes)');
  } else {
    expect(find.byKey(repaintKey), findsOneWidget);
  }
  await tester.pumpWidget(const SizedBox());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('capture_01_sos', (tester) async {
    final api = ApiClient();
    final socket = CoordinationSocket();
    await _renderAndSave(
      tester,
      SosScreen(api: api, socket: socket),
      '01_sos_screen',
    );
  });

  testWidgets('capture_03_sos_home', (tester) async {
    await _renderAndSave(tester, const AppShell(initialTab: 2), '03_sos_screen');
  });

  testWidgets('capture_04_alerts', (tester) async {
    await _renderAndSave(tester, const AppShell(initialTab: 1), '04_alerts_screen');
  });

  testWidgets('capture_05_map', (tester) async {
    await _renderAndSave(tester, const AppShell(initialTab: 0), '05_map_screen');
  });

  testWidgets('capture_06_countdown', (tester) async {
    final api = ApiClient();
    final socket = CoordinationSocket();
    await _renderAndSave(
      tester,
      Stack(
        children: [
          SosScreen(api: api, socket: socket),
          SosCountdownDialog(
            onConfirmed: () {},
            onCanceled: () {},
          ),
        ],
      ),
      '06_countdown_dialog',
    );
  });

  testWidgets('capture_07_voice', (tester) async {
    final api = ApiClient();
    final socket = CoordinationSocket();
    await _renderAndSave(
      tester,
      Stack(
        children: [
          SosScreen(api: api, socket: socket),
          VoiceReportDialog(
            onSubmitted: (_) {},
            onCanceled: () {},
          ),
        ],
      ),
      '07_voice_dialog',
    );
  });
}
