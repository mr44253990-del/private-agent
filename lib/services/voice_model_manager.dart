import 'dart:async';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On-demand download manager for offline voice models (Phase 1 item (e)).
/// Nothing is bundled in the APK: models download only when the user asks,
/// with size shown, progress, cancel, and delete. Wi-Fi-only is the default.
///
/// Sources (verify before shipping a new model — providers move files):
/// - Vosk models: https://alphacephei.com/vosk/models
/// - Piper voices: https://huggingface.co/rhasspy/piper-voices
class OfflineModel {
  final String id;
  final String name;
  final String language;
  final String url;
  final int sizeBytes;
  final String kind; // 'vosk' or 'piper'
  const OfflineModel({
    required this.id,
    required this.name,
    required this.language,
    required this.url,
    required this.sizeBytes,
    required this.kind,
  });

  String get sizeLabel =>
      sizeBytes >= 1024 * 1024
          ? '${(sizeBytes / (1024 * 1024)).toStringAsFixed(0)} MB'
          : '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
}

class VoiceModelManager {
  static const List<OfflineModel> availableModels = [
    OfflineModel(
      id: 'vosk-en-small',
      name: 'Vosk English (small)',
      language: 'en',
      url: 'https://alphacephei.com/vosk/models/vosk-model-small-en-us-0.15.zip',
      sizeBytes: 40 * 1024 * 1024,
      kind: 'vosk',
    ),
    OfflineModel(
      id: 'vosk-bn-small',
      name: 'Vosk Bengali (small)',
      language: 'bn',
      url: 'https://alphacephei.com/vosk/models/vosk-model-small-bn-0.4.zip',
      sizeBytes: 40 * 1024 * 1024,
      kind: 'vosk',
    ),
    OfflineModel(
      id: 'piper-en-lessac',
      name: 'Piper English — Lessac (medium)',
      language: 'en',
      url:
          'https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx',
      sizeBytes: 63 * 1024 * 1024,
      kind: 'piper',
    ),
  ];

  /// The Piper voice also needs its .onnx.json config next to the model.
  static String piperConfigUrl(OfflineModel m) => '${m.url}.json';

  static Future<Directory> get _modelsDir async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/voice_models');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<String> modelPath(OfflineModel m) async {
    final dir = await _modelsDir;
    final fileName = m.url.split('/').last;
    return '${dir.path}/${m.id}_$fileName';
  }

  static Future<bool> isDownloaded(OfflineModel m) async {
    if (m.kind == 'vosk') {
      // Vosk models are extracted into app docs/models/<name>.
      final name = m.url.split('/').last.replaceAll('.zip', '');
      final dir = await _voskModelsDir;
      return Directory(pth.join(dir.path, name)).exists();
    }
    final path = await modelPath(m);
    final file = File(path);
    if (!await file.exists()) return false;
    // A truncated download is not a model.
    final size = await file.length();
    return size > 1024 * 100;
  }

  static Future<void> delete(OfflineModel m) async {
    final path = await modelPath(m);
    final file = File(path);
    if (await file.exists()) await file.delete();
    final config = File('$path.json');
    if (await config.exists()) await config.delete();
  }

  static Future<Directory> get _voskModelsDir async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(pth.join(docs.path, 'models'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Download with progress (0..1) and cancellation. Throws on failure.
  /// Vosk models are zip files: downloaded, then extracted into
  /// app docs/models/<name> (the layout a Vosk plugin expects).
  static Future<void> download(
    OfflineModel m, {
    required void Function(double progress) onProgress,
    required bool Function() isCancelled,
    bool wifiOnly = true,
  }) async {
    if (m.kind == 'vosk') {
      final client = http.Client();
      try {
        final response = await client
            .get(Uri.parse(m.url))
            .timeout(const Duration(minutes: 10));
        if (response.statusCode != 200) {
          throw Exception('Download failed: HTTP ${response.statusCode}');
        }
        if (isCancelled()) throw Exception('Download cancelled');
        onProgress(0.8);
        final dir = await _voskModelsDir;
        final archive = ZipDecoder().decodeBytes(response.bodyBytes);
        extractArchiveToDisk(archive, dir.path);
        onProgress(1.0);
      } finally {
        client.close();
      }
      return;
    }
    final path = await modelPath(m);
    final file = File(path);
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(m.url));
      final response = await client.send(request).timeout(
        const Duration(minutes: 10),
      );
      if (response.statusCode != 200) {
        throw Exception('Download failed: HTTP ${response.statusCode}');
      }
      final total = response.contentLength ?? m.sizeBytes;
      var received = 0;
      final sink = file.openWrite();
      await for (final chunk in response.stream) {
        if (isCancelled()) {
          await sink.close();
          await file.delete();
          throw Exception('Download cancelled');
        }
        received += chunk.length;
        sink.add(chunk);
        if (total > 0) onProgress(received / total);
      }
      await sink.close();
      if (await file.length() < 1024 * 100) {
        throw Exception('Downloaded file looks truncated');
      }
      // Piper voices need the .onnx.json config file too.
      if (m.kind == 'piper') {
        final configReq = http.Request(
          'GET',
          Uri.parse(piperConfigUrl(m)),
        );
        final configRes = await client.send(configReq).timeout(
          const Duration(seconds: 60),
        );
        if (configRes.statusCode == 200) {
          final configFile = File('$path.json');
          await configFile.writeAsBytes(await configRes.stream.toBytes());
        }
      }
    } finally {
      client.close();
    }
  }

  static Future<String?> downloadedModelPath(String kind, String language) async {
    if (kind == 'vosk') {
      for (final m in availableModels) {
        if (m.kind == 'vosk' && m.language == language) {
          final name = m.url.split('/').last.replaceAll('.zip', '');
          final dir = await _voskModelsDir;
          final modelDir = Directory(pth.join(dir.path, name));
          if (await modelDir.exists()) return modelDir.path;
        }
      }
      return null;
    }
    for (final m in availableModels) {
      if (m.kind == kind && m.language == language && await isDownloaded(m)) {
        return modelPath(m);
      }
    }
    // Any language fallback for the kind.
    for (final m in availableModels) {
      if (m.kind == kind && await isDownloaded(m)) return modelPath(m);
    }
    return null;
  }

  static Future<bool> wifiOnlyDownloads() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('voice_wifi_only_downloads') ?? true;
  }
}
