import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:localsend_app/util/chat_clipboard_helper.dart';
import 'package:localsend_app/util/chat_drop_helper.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('buildCrossFilesFromClipboardPayload persists RAM screenshot bytes to durable local PNG path', () async {
    final tempDir = await Directory.systemTemp.createTemp('localsend_clip_img_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    // Minimal valid PNG signature header bytes.
    final fakePng = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4]);
    final payload = ChatClipboardPayload(
      imageBytes: fakePng,
      imageFileName: 'screenshot_test.png',
    );

    final files = await buildCrossFilesFromClipboardPayload(
      payload,
      imageStorageDirOverride: tempDir,
    );

    expect(files.length, 1);
    expect(files.first.fileType, FileType.image);
    expect(files.first.path, isNotNull);
    expect(File(files.first.path!).existsSync(), isTrue);
    expect(File(files.first.path!).readAsBytesSync(), fakePng);
  });

  test('collectDirectoryCrossFiles recursively collects files and skips OS metadata junk', () async {
    final tempDir = await Directory.systemTemp.createTemp('localsend_drop_dir_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final subDir = Directory(p.join(tempDir.path, 'nested'))..createSync();
    final f1 = File(p.join(tempDir.path, 'doc.txt'))..writeAsStringSync('hello');
    final f2 = File(p.join(subDir.path, 'photo.jpg'))..writeAsBytesSync([1, 2, 3]);
    File(p.join(tempDir.path, '.DS_Store')).writeAsStringSync('junk');
    File(p.join(subDir.path, 'Thumbs.db')).writeAsStringSync('junk');

    final collected = await collectDirectoryCrossFiles(tempDir.path);
    final paths = collected.map((e) => e.path).toSet();

    expect(paths, {f1.path, f2.path});
  });

  test('parseWindowsUrlShortcutContent extracts valid HTTP/HTTPS URL', () {
    const urlFileContent = '''
[InternetShortcut]
URL=https://example.com/images/banner.png
IconIndex=0
''';
    expect(parseWindowsUrlShortcutContent(urlFileContent), 'https://example.com/images/banner.png');
    expect(parseWindowsUrlShortcutContent('[InternetShortcut]\nURL=file:///C:/secret.txt'), isNull);
  });

  test('resolveDroppedItems handles folders, browser image URLs, and non-image web links', () async {
    final tempDir = await Directory.systemTemp.createTemp('localsend_resolve_drop_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final folder = Directory(p.join(tempDir.path, 'album'))..createSync();
    final localImg = File(p.join(folder.path, 'pic1.png'))..writeAsBytesSync([1, 2, 3]);
    final urlShortcut = File(p.join(tempDir.path, 'page.url'))
      ..writeAsStringSync('[InternetShortcut]\nURL=https://localsend.org\n');
    final storeDir = Directory(p.join(tempDir.path, 'store'));

    final payload = await resolveDroppedItems(
      [
        XFile(folder.path),
        XFile('https://cdn.example.com/cat.png'),
        XFile(urlShortcut.path),
      ],
      imageStorageDirOverride: storeDir,
      imageFetcher: (uri) async {
        if (uri.path.endsWith('.png')) {
          return (
            bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 9, 8, 7]),
            contentType: 'image/png',
          );
        }
        return null;
      },
    );

    expect(payload.files.length, 2);
    expect(payload.files.any((f) => f.path == localImg.path), isTrue);
    expect(payload.files.any((f) => f.name == 'cat.png' && File(f.path!).existsSync()), isTrue);
    expect(payload.linkUrls, ['https://localsend.org']);
  });
}
