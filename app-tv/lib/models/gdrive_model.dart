class GDriveSourceModel {
  final String id;
  final String name;
  final String folderId;
  final String url;
  final bool enabled;
  final bool isPrivate;
  final int count;
  final String? createdAt;

  const GDriveSourceModel({
    required this.id,
    required this.name,
    required this.folderId,
    required this.url,
    this.enabled = true,
    this.isPrivate = false,
    this.count = 0,
    this.createdAt,
  });

  factory GDriveSourceModel.fromJson(Map<String, dynamic> json) {
    return GDriveSourceModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Thư mục Google Drive',
      folderId: json['folderId']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      enabled: json['enabled'] != false,
      isPrivate: json['isPrivate'] == true,
      count: (json['count'] as num?)?.toInt() ?? int.tryParse(json['count']?.toString() ?? '0') ?? 0,
      createdAt: json['createdAt']?.toString(),
    );
  }
}

class GDriveItemModel {
  final String id;
  final String name;
  final bool isFolder;
  final bool isAudio;
  final int size;
  final String formattedSize;
  final String mimeType;
  final String? thumbnailUrl;
  final String? subtitleFileId;
  final String? subtitleName;
  final String? folderId;
  final String? folderName;
  final String? folderPath;

  const GDriveItemModel({
    required this.id,
    required this.name,
    required this.isFolder,
    this.isAudio = false,
    this.size = 0,
    this.formattedSize = '',
    this.mimeType = '',
    this.thumbnailUrl,
    this.subtitleFileId,
    this.subtitleName,
    this.folderId,
    this.folderName,
    this.folderPath,
  });

  factory GDriveItemModel.fromJson(Map<String, dynamic> json) {
    final mime = json['mimeType']?.toString() ?? '';
    final nameStr = json['name']?.toString() ?? '';
    final nameLower = nameStr.toLowerCase();
    final isAud = json['isAudio'] == true ||
        mime.startsWith('audio/') ||
        ['.mp3', '.flac', '.m4a', '.wav', '.aac', '.ogg', '.dsf', '.wma', '.alac'].any((ext) => nameLower.endsWith(ext));

    return GDriveItemModel(
      id: json['id']?.toString() ?? '',
      name: nameStr,
      isFolder: json['isFolder'] == true,
      isAudio: isAud,
      size: (json['size'] as num?)?.toInt() ?? int.tryParse(json['size']?.toString() ?? '0') ?? 0,
      formattedSize: json['formattedSize']?.toString() ?? '',
      mimeType: mime,
      thumbnailUrl: json['thumbnailUrl']?.toString(),
      subtitleFileId: json['subtitleFileId']?.toString(),
      subtitleName: json['subtitleName']?.toString(),
      folderId: json['folderId']?.toString(),
      folderName: json['folderName']?.toString(),
      folderPath: json['folderPath']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'isFolder': isFolder,
      'isAudio': isAudio,
      'size': size,
      'formattedSize': formattedSize,
      'mimeType': mimeType,
      'thumbnailUrl': thumbnailUrl,
      'subtitleFileId': subtitleFileId,
      'subtitleName': subtitleName,
      'folderId': folderId,
      'folderName': folderName,
      'folderPath': folderPath,
    };
  }
}

class GDriveFolderContentResult {
  final String folderId;
  final List<GDriveItemModel> folders;
  final List<GDriveItemModel> allFolders;
  final List<GDriveItemModel> videos;
  final List<GDriveItemModel> allVideos;
  final List<GDriveItemModel> audios;
  final List<GDriveItemModel> allAudios;
  final int totalVideos;
  final int totalAudios;
  final int totalFolders;
  final int totalItems;

  const GDriveFolderContentResult({
    required this.folderId,
    required this.folders,
    required this.allFolders,
    required this.videos,
    required this.allVideos,
    this.audios = const [],
    this.allAudios = const [],
    required this.totalVideos,
    this.totalAudios = 0,
    required this.totalFolders,
    required this.totalItems,
  });

  static List<GDriveItemModel> _parseItemList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => GDriveItemModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  factory GDriveFolderContentResult.fromJson(Map<String, dynamic> json) {
    final folderList = _parseItemList(json['folders']);
    final videoList = _parseItemList(json['videos']);
    final audioList = _parseItemList(json['audios']);
    // App TV chỉ dùng danh sách trực tiếp (folders/videos/audios); tham chiếu cùng list để tiết kiệm 50% RAM
    final allFolderList = json['allFolders'] is List ? _parseItemList(json['allFolders']) : folderList;
    final allVideoList = json['allVideos'] is List ? _parseItemList(json['allVideos']) : videoList;
    final allAudioList = json['allAudios'] is List ? _parseItemList(json['allAudios']) : audioList;

    return GDriveFolderContentResult(
      folderId: json['folderId']?.toString() ?? '',
      folders: folderList,
      allFolders: allFolderList,
      videos: videoList,
      allVideos: allVideoList,
      audios: audioList,
      allAudios: allAudioList,
      totalVideos: (json['totalVideos'] as num?)?.toInt() ?? allVideoList.length,
      totalAudios: (json['totalAudios'] as num?)?.toInt() ?? allAudioList.length,
      totalFolders: (json['totalFolders'] as num?)?.toInt() ?? allFolderList.length,
      totalItems: (json['totalItems'] as num?)?.toInt() ?? (allVideoList.length + allAudioList.length + folderList.length),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'folderId': folderId,
      'folders': folders.map((e) => e.toJson()).toList(),
      'videos': videos.map((e) => e.toJson()).toList(),
      'audios': audios.map((e) => e.toJson()).toList(),
      'totalVideos': totalVideos,
      'totalAudios': totalAudios,
      'totalFolders': totalFolders,
      'totalItems': totalItems,
    };
  }
}
