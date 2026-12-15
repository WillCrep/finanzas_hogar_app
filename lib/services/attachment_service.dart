import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

class LocalAttachmentFile {
  final String filePath;
  final String fileName;
  final String? mimeType;

  const LocalAttachmentFile({
    required this.filePath,
    required this.fileName,
    this.mimeType,
  });
}

class AttachmentService {
  static Future<List<LocalAttachmentFile>> pickFiles() async {
    final choice = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'pdf',
        'doc',
        'docx',
        'xls',
        'xlsx',
        'jpg',
        'jpeg',
        'png',
      ],
      allowMultiple: true,
      withData: true,
    );
    if (choice == null) return [];
    return _persist(choice.files);
  }

  static Future<void> deletePersistedFiles(Iterable<String> filePaths) async {
    final directory = await getApplicationDocumentsDirectory();
    final attachmentsDirectory = path.normalize(
      path.absolute(path.join(directory.path, 'attachments')),
    );
    for (final filePath in filePaths) {
      final normalizedPath = path.normalize(path.absolute(filePath));
      if (!path.isWithin(attachmentsDirectory, normalizedPath)) continue;
      final file = File(normalizedPath);
      if (await file.exists()) await file.delete();
    }
  }

  static Future<List<LocalAttachmentFile>> takePhoto() async {
    final photo = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
    );
    if (photo == null) return [];
    return _persist([
      PlatformFile(
        name: path.basename(photo.path),
        path: photo.path,
        size: await File(photo.path).length(),
      ),
    ]);
  }

  static Future<List<LocalAttachmentFile>> _persist(
    List<PlatformFile> files,
  ) async {
    final directory = await getApplicationDocumentsDirectory();
    final target = Directory(path.join(directory.path, 'attachments'));
    if (!await target.exists()) await target.create(recursive: true);
    final saved = <LocalAttachmentFile>[];
    for (final source in files) {
      final name =
          '${DateTime.now().microsecondsSinceEpoch}_${path.basename(source.name)}';
      final destination = File(path.join(target.path, name));
      if (source.bytes != null) {
        await destination.writeAsBytes(source.bytes!);
      } else if (source.path != null) {
        await File(source.path!).copy(destination.path);
      } else {
        continue;
      }
      saved.add(
        LocalAttachmentFile(
          filePath: destination.path,
          fileName: source.name,
          mimeType: _mimeType(source.name),
        ),
      );
    }
    return saved;
  }

  static String? _mimeType(String name) {
    switch (path.extension(name).toLowerCase()) {
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.png':
        return 'image/png';
      case '.pdf':
        return 'application/pdf';
      case '.doc':
        return 'application/msword';
      case '.docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      default:
        return null;
    }
  }
}
