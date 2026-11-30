import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../models/chat_message.dart';
import 'pink_theme.dart';
import 'neon_robot.dart';

/// Phase 5 item 2 — chat restyled: modern glass bubbles, user right
/// (pink gradient) / assistant left (dark glass + robot avatar),
/// subtle timestamps, smooth entrance animation, no clutter.
/// Phase 5 item 4 — an action result never shows raw JSON/code: it
/// renders as an [ActionStatusCard] ("✓ Done — <what happened>").
class MessageBubble extends StatelessWidget {
  final ChatMessage message;

  const MessageBubble({super.key, required this.message});

  bool get _looksLikeRawCode {
    final t = message.content.trimLeft();
    return t.startsWith('{') || t.startsWith('[') || t.startsWith('```');
  }

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;

    // Action result card (item 4): friendly text only, never raw JSON.
    if (message.actionResult != null) {
      final result = message.actionResult!;
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 260),
        builder: (_, v, child) => Opacity(opacity: v, child: child),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const NeonRobotFace(size: 30),
              const SizedBox(width: 8),
              Expanded(
                child: ActionStatusCard(
                  label: friendlyActionLabel(
                    result.actionType,
                    const <String, dynamic>{},
                  ),
                  done: true,
                  success: result.success,
                  detail: friendlyActionText(
                    message.content,
                    // The fallback must be sanitised too — result.details
                    // can itself be raw JSON; never let it through raw.
                    fallback: friendlyActionText(
                      result.details,
                      fallback: 'Done.',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final text = _looksLikeRawCode
        ? friendlyActionText(message.content)
        : message.content;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, (1 - v) * 6),
          child: child,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment:
              isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            if (!isUser) ...[
              const NeonRobotFace(size: 30),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.78,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  gradient: isUser
                      ? const LinearGradient(
                          colors: [Color(0xFFF472B6), Color(0xFFDB2777)],
                        )
                      : null,
                  color: isUser ? null : Colors.white.withOpacity(0.06),
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(20),
                    topRight: const Radius.circular(20),
                    bottomLeft: Radius.circular(isUser ? 20 : 5),
                    bottomRight: Radius.circular(isUser ? 5 : 20),
                  ),
                  border: isUser
                      ? null
                      : Border.all(
                          color: PinkTheme.pink.withOpacity(0.28),
                        ),
                  boxShadow: [
                    BoxShadow(
                      color: (isUser ? PinkTheme.pink : Colors.black)
                          .withOpacity(isUser ? 0.35 : 0.3),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isUser)
                      SelectableText(
                        text,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                        ),
                      )
                    else
                      MarkdownBody(
                        data: text,
                        selectable: true,
                        styleSheet: MarkdownStyleSheet(
                          p: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            height: 1.45,
                          ),
                          listBullet: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                          ),
                          code: const TextStyle(
                            color: Color(0xFFF9A8D4),
                            fontSize: 13,
                          ),
                        ),
                      ),
                    const SizedBox(height: 3),
                    Text(
                      _formatTime(message.timestamp),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: isUser
                            ? Colors.white.withOpacity(0.65)
                            : Colors.white.withOpacity(0.4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}
