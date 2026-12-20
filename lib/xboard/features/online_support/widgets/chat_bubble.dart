import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/conversation.dart';
import '../services/ticket_service.dart';

class SupportAvatar extends StatelessWidget {
  final double size;
  const SupportAvatar({super.key, this.size = 34});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .38),
          gradient: const LinearGradient(
            colors: [Color(0xff497aff), Color(0xff6c42df)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Icon(
          Icons.support_agent_rounded,
          color: Colors.white,
          size: size * .68,
        ),
      );
}

Future<void> viewPhoto(BuildContext context, Uint8List bytes) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.black87,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Center(
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 12,
                top: 12,
                child: IconButton.filledTonal(
                  tooltip: '关闭预览',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
      ),
    );

class ChatBubble extends StatelessWidget {
  final SupportMessage message;
  final Conversation source;
  final int thread;
  const ChatBubble({
    super.key,
    required this.message,
    required this.source,
    required this.thread,
  });
  @override
  Widget build(BuildContext context) {
    final mine = message.mine == true;
    final c = Theme.of(context).colorScheme;
    final ink = mine ? c.onPrimary : c.onSurface;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment:
            mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (!mine) ...[const SupportAvatar(), const SizedBox(width: 8)],
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (MediaQuery.sizeOf(context).width * .75).clamp(
                  169,
                  460,
                ),
              ),
              child: Column(
                crossAxisAlignment:
                    mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: mine ? c.primary : c.surfaceContainerLow,
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(mine ? 18 : 5),
                        topRight: Radius.circular(mine ? 5 : 18),
                        bottomLeft: const Radius.circular(18),
                        bottomRight: const Radius.circular(18),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (message.text.isNotEmpty)
                            SelectableText(
                              message.text,
                              style: TextStyle(
                                color: ink,
                                fontSize: 15,
                                height: 1.48,
                              ),
                            ),
                          if (message.hasPhotos)
                            Padding(
                              padding: EdgeInsets.only(
                                top: message.text.isEmpty ? 0 : 8,
                              ),
                              child: _Photos(
                                key: ValueKey((thread, message.id)),
                                load: () => source.photos(thread, message.id!),
                                ink: ink,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (message.sentAt != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 5, left: 2, right: 2),
                      child: Text(
                        DateFormat('MM/dd  HH:mm').format(message.sentAt!),
                        style: TextStyle(
                          color: c.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Photos extends StatefulWidget {
  final Future<List<Uint8List>> Function() load;
  final Color ink;
  const _Photos({super.key, required this.load, required this.ink});
  @override
  State<_Photos> createState() => _PhotosState();
}

class _PhotosState extends State<_Photos> {
  late Future<List<Uint8List>> images = widget.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Uint8List>>(
        future: images,
        builder: (context, state) {
          if (state.hasError) {
            return TextButton(
              onPressed: () => setState(() => images = widget.load()),
              child: Text('重新加载图片', style: TextStyle(color: widget.ink)),
            );
          }
          if (!state.hasData) {
            return SizedBox(
              width: 80,
              height: 62,
              child: Center(
                child: CircularProgressIndicator(
                    color: widget.ink, strokeWidth: 2),
              ),
            );
          }
          return Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final photo in state.data!)
                Semantics(
                  label: '查看大图',
                  button: true,
                  child: GestureDetector(
                    onTap: () => viewPhoto(context, photo),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        photo,
                        cacheWidth: 420,
                        width: state.data!.length == 1 ? 172 : 84,
                        height: state.data!.length == 1 ? 132 : 84,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            Icon(Icons.broken_image_rounded, color: widget.ink),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}
