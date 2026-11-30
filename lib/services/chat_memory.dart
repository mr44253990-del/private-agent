import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Lightweight per-chat memory (Phase 2 item 12).
///
/// - "মনে রাখো …" / "remember …" in chat saves a fact.
/// - Retrieval is token-efficient: only the top-N facts whose keywords
///   overlap the current message are injected into the LLM context —
///   never the whole memory file.
/// - Stored as one JSONL file (facts.jsonl); no database, no ML model,
///   survives restart, adds ~0 to the APK.
class ChatMemory {
  static const int maxFacts = 200;
  static const int retrieveTopN = 5;

  final List<_Fact> _facts = [];
  bool _loaded = false;

  static final ChatMemory instance = ChatMemory._();
  ChatMemory._();

  Future<File> get _file async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/chat_memory_facts.jsonl');
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = await _file;
      if (!await file.exists()) return;
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          _facts.add(_Fact.fromJson(jsonDecode(line) as Map<String, dynamic>));
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final file = await _file;
      await file.writeAsString(
        _facts.map((f) => jsonEncode(f.toJson())).join('\n'),
      );
    } catch (_) {}
  }

  /// True when the user asks the assistant to remember something.
  static bool isRememberRequest(String text) {
    final t = text.toLowerCase().trim();
    return t.startsWith('মনে রাখো') ||
        t.startsWith('mone rakho') ||
        t.startsWith('remember ') ||
        t.startsWith('remember that') ||
        t.contains('মনে রাখবে') ||
        t.contains('please remember');
  }

  static String stripRememberPrefix(String text) {
    var t = text.trim();
    for (final p in [
      'মনে রাখো',
      'mone rakho',
      'remember that',
      'remember ',
      'please remember ',
    ]) {
      if (t.toLowerCase().startsWith(p)) {
        t = t.substring(p.length).trim();
        break;
      }
    }
    return t;
  }

  /// Save a fact for [chatId] ('global' when no chat is open).
  Future<void> remember(String text, {String chatId = 'global'}) async {
    await _load();
    final clean = stripRememberPrefix(text);
    if (clean.isEmpty) return;
    _facts.removeWhere((f) => f.text.toLowerCase() == clean.toLowerCase());
    _facts.add(
      _Fact(text: clean, chatId: chatId, createdAt: DateTime.now()),
    );
    if (_facts.length > maxFacts) {
      _facts.removeRange(0, _facts.length - maxFacts);
    }
    await _persist();
  }

  /// Top-N facts relevant to [message], chat-scoped first, then global.
  Future<List<String>> retrieveRelevant(String message, {String chatId = 'global'}) async {
    await _load();
    if (_facts.isEmpty) return [];
    final query = _keywords(message);
    if (query.isEmpty) return [];
    final scored = <(_Fact, double)>[];
    for (final f in _facts) {
      final factWords = _keywords(f.text);
      if (factWords.isEmpty) continue;
      final overlap = query.intersection(factWords).length;
      if (overlap == 0) continue;
      var score = overlap / factWords.length;
      if (f.chatId == chatId) score += 0.25; // same chat wins ties
      scored.add((f, score));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored.take(retrieveTopN).map((e) => e.$1.text).toList();
  }

  /// Short context block to prepend to the LLM system prompt, or ''.
  Future<String> contextBlock(String message, {String chatId = 'global'}) async {
    final facts = await retrieveRelevant(message, chatId: chatId);
    if (facts.isEmpty) return '';
    return 'Things you remember about the user (use only if relevant):\n${facts.map((f) => '- $f').join('\n')}';
  }

  Future<int> get count async {
    await _load();
    return _facts.length;
  }

  Future<List<String>> allFacts() async {
    await _load();
    return _facts.map((f) => f.text).toList();
  }

  Future<void> forget(String text) async {
    await _load();
    _facts.removeWhere((f) => f.text.toLowerCase() == text.toLowerCase());
    await _persist();
  }

  Set<String> _keywords(String text) {
    const stop = {
      'the', 'a', 'an', 'and', 'or', 'to', 'of', 'in', 'on', 'is', 'are',
      'i', 'you', 'my', 'me', 'do', 'does', 'please', 'that', 'this',
    };
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 2 && !stop.contains(w))
        .toSet();
  }
}

class _Fact {
  final String text;
  final String chatId;
  final DateTime createdAt;
  _Fact({required this.text, required this.chatId, required this.createdAt});

  Map<String, dynamic> toJson() => {
    'text': text,
    'chatId': chatId,
    'createdAt': createdAt.toIso8601String(),
  };

  factory _Fact.fromJson(Map<String, dynamic> j) => _Fact(
    text: j['text'] as String? ?? '',
    chatId: j['chatId'] as String? ?? 'global',
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}
