import 'models.dart';

/// Files as people think of them: a folder is one thing, however many files
/// it holds.
class FileGroup {
  FileGroup({required this.name, required this.isFolder, this.isText = false});

  final String name;
  final bool isFolder;
  final bool isText;
  int files = 0;
  int size = 0;

  String get label =>
      isFolder ? '$name ($files file${files == 1 ? '' : 's'})' : name;
}

/// The folder a relative path like "Trip/day 1/a.jpg" starts with.
String? topFolder(String? path) => path?.split('/').first;

List<FileGroup> groupFiles(Iterable<OfferedFile> files) {
  final folders = <String, FileGroup>{};
  final groups = <FileGroup>[];
  for (final file in files) {
    final folder = topFolder(file.path);
    FileGroup add(FileGroup group) {
      groups.add(group);
      return group;
    }

    final group = folder == null
        ? add(FileGroup(name: file.name, isFolder: false, isText: file.isText))
        : folders[folder] ??= add(FileGroup(name: folder, isFolder: true));
    group.files++;
    group.size += file.size;
  }
  return groups;
}
