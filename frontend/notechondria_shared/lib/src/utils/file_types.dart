import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

/// iOS requires a UTI for each filtered group. Web and desktop use MIME
/// types and extensions. Only the Portal splash screen accepts GIFs.
List<XTypeGroup> imageFileTypes(
        {String label = 'Images', bool allowGif = false}) =>
    [
      XTypeGroup(
        label: label,
        extensions: ['png', 'jpg', 'jpeg', if (allowGif) 'gif', 'webp'],
        mimeTypes: [
          'image/png',
          'image/jpeg',
          if (allowGif) 'image/gif',
          'image/webp',
        ],
        uniformTypeIdentifiers: [
          'public.png',
          'public.jpeg',
          if (allowGif) 'com.compuserve.gif',
          'org.webmproject.webp',
        ],
      ),
    ];

List<XTypeGroup> deviceArchiveTypes(String label) {
  // Android maps extensions to MIME types and silently drops .nchron and
  // .env, leaving only ZIP selectable. The importer verifies the contents.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return const [];
  }
  return [
    XTypeGroup(
      label: label,
      uniformTypeIdentifiers: const ['public.data'],
      extensions: const ['nchron', 'zip', 'env'],
    ),
  ];
}
