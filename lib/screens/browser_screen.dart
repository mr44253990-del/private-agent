import 'dart:async';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../services/browser_service.dart';

/// Full-screen in-app browser.
///
/// The agent drives this browser in the background (see BrowserService);
/// the user can take over at any time with the "Take over" button at the
/// top. Tabs, cookies and storage persist — logins stay saved across
/// restarts because the WebView profile is never cleared here.
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key});

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  final BrowserService _browser = BrowserService.instance;
  final Map<String, WebViewController> _controllers = {};
  final TextEditingController _urlController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _urlController.text = _browser.activeTab?.url ?? '';
  }

  WebViewController _controllerFor(String tabId, String url) {
    return _controllers.putIfAbsent(tabId, () {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onUrlChange: (change) {
              final u = change.url;
              if (u != null && _browser.activeTab?.id == tabId) {
                unawaited(_browser.updateActiveUrl(u));
                if (mounted) {
                  setState(() => _urlController.text = u);
                }
              }
            },
            onPageFinished: (u) {
              if (_browser.activeTab?.id == tabId && mounted) {
                setState(() => _urlController.text = u);
              }
            },
          ),
        )
        ..loadRequest(Uri.parse(url));
      return controller;
    });
  }

  Future<void> _go(String url) async {
    await _browser.openUrl(url);
    final tab = _browser.activeTab;
    if (tab == null) return;
    final c = _controllers[tab.id];
    if (c != null) {
      await c.loadRequest(Uri.parse(tab.url));
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tab = _browser.activeTab;
    final controller = tab == null
        ? null
        : _controllerFor(tab.id, tab.url);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Browser'),
        actions: [
          if (_browser.agentActive)
            FilledButton.icon(
              onPressed: () async {
                await _browser.requestTakeover();
                if (mounted) {
                  setState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('You took over the browser. The agent stopped driving it.'),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.pan_tool_rounded, size: 18),
              label: const Text('Take over'),
            ),
          IconButton(
            icon: const Icon(Icons.add_rounded),
            tooltip: 'New tab',
            onPressed: () async {
              await _browser.newTab();
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Tabs row.
          SizedBox(
            height: 44,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _browser.tabs.length,
              itemBuilder: (context, i) {
                final t = _browser.tabs[i];
                final selected = i == _browser.activeIndex;
                return GestureDetector(
                  onTap: () async {
                    await _browser.selectTab(i);
                    if (mounted) {
                      setState(
                        () => _urlController.text =
                            _browser.activeTab?.url ?? '',
                      );
                    }
                  },
                  child: Container(
                    margin: const EdgeInsets.all(6),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: selected
                          ? Theme.of(context).colorScheme.primaryContainer
                          : Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        Text(
                          t.title.isNotEmpty ? t.title : t.url,
                          style: const TextStyle(fontSize: 12),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${i + 1}/${_browser.tabs.length}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          // Address bar + prev/next.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Previous tab',
                  onPressed: () async {
                    await _browser.previousTab();
                    if (mounted) {
                      setState(
                        () => _urlController.text =
                            _browser.activeTab?.url ?? '',
                      );
                    }
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.arrow_forward_rounded),
                  tooltip: 'Next tab',
                  onPressed: () async {
                    await _browser.nextTab();
                    if (mounted) {
                      setState(
                        () => _urlController.text =
                            _browser.activeTab?.url ?? '',
                      );
                    }
                  },
                ),
                Expanded(
                  child: TextField(
                    controller: _urlController,
                    decoration: const InputDecoration(
                      hintText: 'Search or type a URL',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 10),
                      isDense: true,
                    ),
                    textInputAction: TextInputAction.go,
                    onSubmitted: _go,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded),
                  tooltip: 'Reload',
                  onPressed: () => controller?.reload(),
                ),
              ],
            ),
          ),
          if (_browser.agentActive)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Text(
                'Agent is working here: ${_browser.agentStatus}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          Expanded(
            child: controller == null
                ? const Center(child: Text('No tab open'))
                : WebViewWidget(controller: controller),
          ),
        ],
      ),
    );
  }
}
