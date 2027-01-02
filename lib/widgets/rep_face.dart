import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// A rep's picture, as the server sent it with the team, or else the first
/// letter of the name.
class RepFace extends StatefulWidget {
  RepFace(Map<String, dynamic> rep, {super.key, this.radius = 20})
    : label = '${rep['label'] ?? ''}',
      picture = rep['picture'] as String?;

  final String label;
  final String? picture;
  final double radius;

  @override
  State<RepFace> createState() => _RepFaceState();
}

class _RepFaceState extends State<RepFace> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(RepFace old) {
    super.didUpdateWidget(old);
    if (old.picture != widget.picture) _read();
  }

  void _read() {
    try {
      _bytes = widget.picture == null ? null : base64Decode(widget.picture!);
    } on FormatException {
      _bytes = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final letter = Text(
      widget.label.characters.firstOrNull ?? '',
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        fontSize: widget.radius * 0.85,
        fontWeight: FontWeight.w800,
        color: AppColors.accentInk,
      ),
    );
    return ExcludeSemantics(
      child: Container(
        width: widget.radius * 2,
        height: widget.radius * 2,
        alignment: Alignment.center,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        child: bytes == null
            ? letter
            : Image.memory(
                bytes,
                width: widget.radius * 2,
                height: widget.radius * 2,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => letter,
              ),
      ),
    );
  }
}
