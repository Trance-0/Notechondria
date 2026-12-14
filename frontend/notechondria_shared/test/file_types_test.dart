import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notechondria_shared/src/utils/file_types.dart';

void main() {
  test('image pickers include Apple types and reserve GIF for splash images',
      () {
    final cover = imageFileTypes().single;
    expect(cover.uniformTypeIdentifiers,
        containsAll(['public.png', 'public.jpeg', 'org.webmproject.webp']));
    expect(cover.extensions, ['png', 'jpg', 'jpeg', 'webp']);
    expect(cover.uniformTypeIdentifiers, isNot(contains('com.compuserve.gif')));
    final splash = imageFileTypes(allowGif: true).single;
    expect(splash.uniformTypeIdentifiers, contains('com.compuserve.gif'));
    expect(splash.extensions, contains('gif'));
    expect(splash.mimeTypes, contains('image/gif'));
  });

  test('Android restore can select custom extensions while iOS has a UTI', () {
    final previous = debugDefaultTargetPlatformOverride;
    addTearDown(() => debugDefaultTargetPlatformOverride = previous);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(deviceArchiveTypes('Archive'), isEmpty);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final archive = deviceArchiveTypes('Archive').single;
    expect(archive.uniformTypeIdentifiers, ['public.data']);
    expect(archive.extensions, ['nchron', 'zip', 'env']);
  }, skip: kIsWeb);
}
