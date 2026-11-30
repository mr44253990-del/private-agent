import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// One background-browser tab. Persisted as JSON so tabs survive a
/// crash or restart; WebView cookies/storage persist separately in the
/// WebView profile, so logins stay saved.
class BrowserTab {
  String id;
  String url;
  String title;
  BrowserTab({required this.id, required this.url, this.title = ''});

  Map<String, dynamic> toJson() => {'id': id, 'url': url, 'title': title};
  factory BrowserTab.fromJson(Map<String, dynamic> j) => BrowserTab(
    id: j['id'] as String? ?? DateTime.now().millisecondsSinceEpoch.toString(),
    url: j['url'] as String? ?? 'https://www.google.com',
    title: j['title'] as String? ?? '',
  );
}

/// In-app background browser the agent can drive.
///
/// - Tabs persist across crash/restart (SharedPreferences JSON).
/// - Login/session persists: the WebView keeps its own cookies and
///   local storage; nothing here clears them.
/// - [agentActive] is true only while the agent is working in the
///   browser — the home preview card is shown only then, hidden
///   otherwise.
/// - [takeoverRequested] is set when the user taps "Take over"; the
///   agent must stop driving the browser when it sees this.
class BrowserService {
  static final BrowserService instance = BrowserService._();
  BrowserService._();

  final StreamController<void> changes = StreamController.broadcast();

  List<BrowserTab> tabs = [];
  int activeIndex = 0;
  bool agentActive = false;
  bool takeoverRequested = false;
  String agentStatus = '';

  BrowserTab? get activeTab =>
      tabs.isEmpty ? null : tabs[activeIndex.clamp(0, tabs.length - 1)];

  int get tabCount => tabs.length;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('browser_tabs');
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List;
        tabs = list
            .map((e) => BrowserTab.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        tabs = [];
      }
    }
    if (tabs.isEmpty) {
      tabs = [
        BrowserTab(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          url: 'https://www.google.com',
          title: 'Google',
        ),
      ];
    }
    activeIndex = (prefs.getInt('browser_active_index') ?? 0).clamp(
      0,
      tabs.length - 1,
    );
    agentActive = prefs.getBool('browser_agent_active') ?? false;
    agentStatus = prefs.getString('browser_agent_status') ?? '';
    changes.add(null);
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'browser_tabs',
      jsonEncode(tabs.map((t) => t.toJson()).toList()),
    );
    await prefs.setInt('browser_active_index', activeIndex);
    await prefs.setBool('browser_agent_active', agentActive);
    await prefs.setString('browser_agent_status', agentStatus);
    changes.add(null);
  }

  Future<void> openUrl(String url, {bool asAgent = false}) async {
    var fixed = url.trim();
    if (!fixed.startsWith('http://') && !fixed.startsWith('https://')) {
      fixed = 'https://$fixed';
    }
    if (tabs.isEmpty) {
      tabs.add(
        BrowserTab(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          url: fixed,
        ),
      );
      activeIndex = 0;
    } else {
      activeTab!.url = fixed;
      activeTab!.title = '';
    }
    if (asAgent) {
      agentActive = true;
      takeoverRequested = false;
      agentStatus = 'Opened $fixed';
    }
    await _persist();
  }

  Future<void> newTab([String url = 'https://www.google.com']) async {
    tabs.add(
      BrowserTab(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        url: url,
      ),
    );
    activeIndex = tabs.length - 1;
    await _persist();
  }

  Future<void> closeTab(int index) async {
    if (tabs.length <= 1 || index < 0 || index >= tabs.length) return;
    tabs.removeAt(index);
    if (activeIndex >= tabs.length) activeIndex = tabs.length - 1;
    await _persist();
  }

  Future<void> selectTab(int index) async {
    if (index < 0 || index >= tabs.length) return;
    activeIndex = index;
    await _persist();
  }

  Future<void> nextTab() async {
    if (tabs.isEmpty) return;
    activeIndex = (activeIndex + 1) % tabs.length;
    await _persist();
  }

  Future<void> previousTab() async {
    if (tabs.isEmpty) return;
    activeIndex = (activeIndex - 1 + tabs.length) % tabs.length;
    await _persist();
  }

  Future<void> updateActiveUrl(String url, {String? title}) async {
    final tab = activeTab;
    if (tab == null) return;
    tab.url = url;
    if (title != null && title.isNotEmpty) tab.title = title;
    await _persist();
  }

  /// The agent finished (or the user took over): hide the preview card.
  Future<void> setAgentActive(bool active, {String status = ''}) async {
    agentActive = active;
    if (status.isNotEmpty) agentStatus = status;
    if (!active) agentStatus = '';
    await _persist();
  }

  /// User takes control while the agent works: agent must stop driving.
  Future<void> requestTakeover() async {
    takeoverRequested = true;
    agentActive = false;
    agentStatus = 'You took over the browser.';
    await _persist();
  }

  void dispose() => changes.close();
}
